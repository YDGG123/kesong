import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;

import '../../player/data/device_identity.dart';
import '../../player/data/prefs.dart';
import '../../player/models/disliked_track.dart';
import '../../player/models/track.dart';
import '../models/account_models.dart';
import 'account_crypto.dart';
import 'account_http.dart';

/// 酷狗账号接口的统一配置；测试时可把所有 host 指向本地 HttpServer。
class KugouAccountHosts {
  const KugouAccountHosts({
    this.loginHost = 'http://login.user.kugou.com',
    this.loginServiceRetryHost = 'https://loginserviceretry.kugou.com',
    this.loginUserHost = 'https://login-user.kugou.com',
    this.gatewayHost = 'https://gateway.kugou.com',
    this.verifyServiceHost = 'https://verifyservice.kugou.com',
    this.kugouVipHost = 'https://kugouvip.kugou.com',
    this.userCenterHost = 'https://usercenter.kugou.com',
    this.userServiceHost = 'https://userservice.kugou.com',
    this.relationUserHost = 'https://relationuser.kugou.com',
  });

  final String loginHost;
  final String loginServiceRetryHost;
  final String loginUserHost;
  final String gatewayHost;
  final String verifyServiceHost;
  final String kugouVipHost;
  final String userCenterHost;
  final String userServiceHost;

  /// 内容黑名单（官方「不喜欢」）所在域名。
  final String relationUserHost;
}

/// 酷狗账号与生态接口（登录、续期、设备注册、VIP、歌单、每日推荐、FM）。
class KugouAccountApi {
  KugouAccountApi({
    AccountHttp? http,
    KeyValueStore? store,
    Random? random,
    DateTime Function()? now,
    this.hosts = const KugouAccountHosts(),
  }) : http = http ?? AccountHttp(),
       store = store ?? MemoryKeyValueStore(),
       random = random ?? Random.secure(),
       _now = now ?? DateTime.now;

  final AccountHttp http;
  final KeyValueStore store;
  final Random random;
  final KugouAccountHosts hosts;
  final DateTime Function() _now;

  // 全账号体系以酷狗概念版为准：appid 3116 + 概念版客户端 + lite 签名盐。
  static const int appId = 3116;
  static const int clientVer = 11440;
  static const int srcAppId = 2919;
  static const int liteAppId = appId;
  static const int liteClientVer = clientVer;
  static const int conceptClientVer = 11621;
  static const String androidSalt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
  static const String webSalt = 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt';
  static const String liteSalt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
  static const String uaAndroid = 'Android16-1070-11440-130-0-LOGIN-wifi';
  static const String uaWeb =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 Mobile/15E148';
  static const String uaDiscovery =
      'Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi';
  // 概念版短信登录 / 续期用的 AES 密钥（与标准版不同）。
  static const String _loginKey = 'c24f74ca2820225badc01946dba4fdf7';
  static const String _loginIv = 'adc01946dba4fdf7';
  static const String _loginT1Key = '5e4ef500e9597fe004bd09a46d8add98';
  static const String _loginT1Iv = '04bd09a46d8add98';
  static const String _loginT2Key = 'fd14b35e3f81af3817a20ae7adae7020';
  static const String _loginT2Iv = '17a20ae7adae7020';
  static const String _macAddress = '02:00:00:00:00:00';
  static const String _gitVersion = '5f0b7c4';

  DeviceIdentity? _cachedDevice;
  String _listsDiagnostic = '';
  List<String> _listsTrace = <String>[];
  List<String> get cloudListsTrace => List<String>.unmodifiable(_listsTrace);
  String get cloudListsDiagnostic => _listsDiagnostic;
  String _curFmMark = '';

  int _unixNow() => _now().millisecondsSinceEpoch ~/ 1000;
  int get _nowMs => _now().millisecondsSinceEpoch;

  // 概念版登录/续期要带 t1/t2（含 guid/dev）——由本机设备标识确定性派生，全程一致。
  String _guidOf(DeviceIdentity device) => md5Hex('moe-guid-${device.mid}');
  String _devOf(DeviceIdentity device) =>
      md5Hex('moe-dev-${device.mid}').toUpperCase();

  String _liteT1(int nowMs) =>
      aesEncrypt('|$nowMs', key: _loginT1Key, iv: _loginT1Iv).cipherHex;

  String _liteT2(DeviceIdentity device, int nowMs) => aesEncrypt(
    '${_guidOf(device)}|0f607264fc6318a92b9e13c65db7cd3c|'
    '$_macAddress|${_devOf(device)}|$nowMs',
    key: _loginT2Key,
    iv: _loginT2Iv,
  ).cipherHex;

  Future<DeviceIdentity> _device() async {
    final current = _cachedDevice;
    if (current != null) return current;
    final loaded = await loadOrCreateDeviceIdentity(store, random: random);
    _cachedDevice = loaded;
    return loaded;
  }

  Map<String, Object?> _baseParams(DeviceIdentity device) => <String, Object?>{
    'dfid': device.dfid,
    'mid': device.mid,
    'uuid': '-',
    'appid': appId,
    'clientver': clientVer,
    'clienttime': _unixNow(),
  };

  Map<String, Object?> _conceptQuery(
    DeviceIdentity device,
    Map<String, Object?> extra,
  ) {
    return <String, Object?>{
      'appid': liteAppId,
      'clientver': conceptClientVer,
      'mid': device.mid,
      'dfid': device.dfid,
      'uuid': '-',
      'srcappid': srcAppId,
      'clienttime': _unixNow(),
      ...extra,
    };
  }

  Map<String, dynamic> _expectJson(
    AccountHttpResponse response, {
    String fallback = '接口返回异常',
  }) {
    if (!response.ok) {
      throw AccountHttpException('$fallback（HTTP ${response.status}）');
    }
    final json = response.json;
    if (json is! Map) throw AccountHttpException('$fallback：返回内容不是 JSON');
    return json.cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> _getSigned(
    String url,
    Map<String, Object?> params, {
    Map<String, String> headers = const <String, String>{},
  }) async {
    final query = <String, Object?>{...params};
    query['signature'] = signSorted(androidSalt, query);
    final response = await http.send(
      withQuery(url, query),
      headers: <String, String>{'User-Agent': uaAndroid, ...headers},
    );
    return _expectJson(response);
  }

  Future<Map<String, dynamic>> _postSigned(
    String url,
    Object body, {
    Map<String, String> headers = const <String, String>{},
    Map<String, Object?> params = const <String, Object?>{},
    int? appid,
    int? clientver,
    String salt = androidSalt,
    String ua = uaAndroid,
  }) async {
    final device = await _device();
    final query = <String, Object?>{..._baseParams(device), ...params};
    if (appid != null) query['appid'] = appid;
    if (clientver != null) query['clientver'] = clientver;
    final bodyText = jsonEncode(body);
    query['signature'] = signSorted(salt, query, bodyText);
    final response = await http.postText(
      withQuery(url, query),
      bodyText,
      headers: <String, String>{'User-Agent': ua, ...headers},
    );
    return _expectJson(response);
  }

  // MARK: - 扫码登录

  Future<QrTicket> createQr() async {
    final device = await _device();
    final params = <String, Object?>{
      'appid': 1014,
      'type': 1,
      'plat': 4,
      'qrcode_txt':
          'https://h5.kugou.com/apps/loginQRCode/html/index.html'
          '?appid=$liteAppId&',
      'srcappid': srcAppId,
      'dfid': device.dfid,
      'mid': device.mid,
      'uuid': '-',
      'clientver': clientVer,
      'clienttime': _unixNow(),
    };
    params['signature'] = signSorted(webSalt, params);
    final response = await http.send(
      withQuery('${hosts.loginUserHost}/v2/qrcode', params),
      headers: <String, String>{'User-Agent': uaWeb},
    );
    final json = _expectJson(response, fallback: '二维码生成失败');
    final data = json['data'];
    final key = data is Map ? '${data['qrcode'] ?? ''}' : '';
    if (key.isEmpty) throw const AccountHttpException('二维码生成失败');
    final image = data is Map ? '${data['qrcode_img'] ?? ''}' : '';
    return QrTicket(key: key, image: image);
  }

  Future<QrPollResult> pollQr(String key) async {
    final device = await _device();
    final params = <String, Object?>{
      'plat': 4,
      'appid': appId,
      'srcappid': srcAppId,
      'qrcode': key,
      'dfid': device.dfid,
      'mid': device.mid,
      'uuid': '-',
      'clientver': clientVer,
      'clienttime': _unixNow(),
    };
    params['signature'] = signSorted(webSalt, params);
    final response = await http.send(
      withQuery('${hosts.loginUserHost}/v2/get_userinfo_qrcode', params),
      headers: <String, String>{'User-Agent': uaWeb},
    );
    final json = _expectJson(response, fallback: '扫码状态查询失败');
    final data = json['data'];
    if (data is! Map) return const QrPollResult(status: QrStatus.waiting);
    final status = int.tryParse('${data['status'] ?? 0}') ?? 0;
    if (status == 0) return const QrPollResult(status: QrStatus.expired);
    if (status == 1) return const QrPollResult(status: QrStatus.waiting);
    if (status == 2) return const QrPollResult(status: QrStatus.scanned);
    if (status == 4 && '${data['token'] ?? ''}'.isNotEmpty) {
      return QrPollResult(
        status: QrStatus.ok,
        token: '${data['token']}',
        userid: '${data['userid'] ?? ''}',
        nickname: '${data['nickname'] ?? ''}',
        avatar: '${data['pic'] ?? ''}',
      );
    }
    return const QrPollResult(status: QrStatus.waiting);
  }

  // MARK: - 短信登录与风控验证

  Future<void> sendSmsCode(String mobile) async {
    final body = <String, Object?>{
      'businessid': 5,
      'mobile': mobile,
      'plat': 3,
    };
    final bodyText = jsonEncode(body);
    final device = await _device();
    final query = <String, Object?>{..._baseParams(device)};
    query['signature'] = signSorted(androidSalt, query, bodyText);
    final response = await http.postText(
      withQuery('${hosts.loginHost}/v7/send_mobile_code', query),
      bodyText,
      headers: <String, String>{'User-Agent': uaAndroid},
    );
    if (!response.ok) {
      throw AccountHttpException('请求失败 HTTP ${response.status}');
    }
    final json = response.json;
    if (json is! Map) throw const AccountHttpException('返回内容不是 JSON');
    final eventId = _riskEventId(json, response.headers);
    final errorCode = int.tryParse('${json['error_code'] ?? 0}') ?? 0;
    final status = int.tryParse('${json['status'] ?? 0}') ?? 0;
    if (eventId.isNotEmpty && (errorCode == 20028 || status == 0)) {
      throw RiskVerificationRequired(eventId);
    }
    if (status != 1) {
      if (errorCode == 20028) {
        throw const AccountHttpException('需要先完成人机验证，但服务端未返回验证事件，请稍后重试');
      }
      final message = '${json['error'] ?? ''}'.isNotEmpty
          ? '${json['error']}'
          : '${json['msg'] ?? ''}'.isNotEmpty
          ? '${json['msg']}'
          : '验证码发送失败，号码或频率可能被限制';
      throw AccountHttpException(message);
    }
  }

  String _riskEventId(Map<dynamic, dynamic> json, Map<String, String> headers) {
    final data = json['data'];
    for (final candidate in <Object?>[
      headers['ssa-code'],
      headers['ssa'],
      headers['ssacode'],
      json['ssaCode'],
      json['ssa_code'],
      data is Map ? data['ssaCode'] : null,
      data is Map ? data['ssa_code'] : null,
    ]) {
      final text = '${candidate ?? ''}'.trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  Future<Map<String, dynamic>> _riskPost(
    String host,
    String path,
    Map<String, Object?> bodyObject, {
    Map<String, Object?> extraParams = const <String, Object?>{},
  }) async {
    final device = await _device();
    final clienttime = _unixNow();
    final bodyText = jsonEncode(bodyObject);
    final params = <String, Object?>{
      'dfid': device.dfid,
      'mid': device.mid,
      'uuid': '-',
      'appid': appId,
      'clientver': clientVer,
      'clienttime': clienttime,
      ...extraParams,
    };
    params['signature'] = signSorted(androidSalt, params, bodyText);
    final response = await http.postText(
      withQuery('$host$path', params),
      bodyText,
      headers: <String, String>{
        'User-Agent': uaDiscovery,
        'dfid': device.dfid,
        'mid': device.mid,
        'clienttime': '$clienttime',
        'kg-rc': '1',
        'kg-thash': '5d816a0',
        'kg-rec': '1',
        'kg-rf': 'B9EDA08A64250DEFFBCADDEE00F8F25F',
      },
    );
    final json = _expectJson(response, fallback: '安全验证请求失败');
    if (json['status'] != 1) {
      final code = int.tryParse('${json['error_code'] ?? 0}') ?? 0;
      final detail = json['data'];
      final text = detail is String && detail.isNotEmpty
          ? detail
          : '${json['msg'] ?? ''}'.isNotEmpty
          ? '${json['msg']}'
          : '安全验证请求失败';
      throw AccountHttpException('$text${code != 0 ? '（$code）' : ''}');
    }
    return json;
  }

  Future<RiskVerifyInfo> fetchRiskVerifyInfo(String eventId) async {
    final json = await _riskPost(
      hosts.gatewayHost,
      '/verifyservice/v3/get_verify_info',
      <String, Object?>{
        'eventid': eventId,
        'userid': 0,
        'platid': 2,
        'rtype': 1,
        'wasm': 1,
        'i': '',
        'sid': '',
        'edt': '',
      },
    );
    final data = json['data'];
    final type = int.tryParse('${data is Map ? data['v_type'] : 23}') ?? 23;
    final txAppId = data is Map ? '${data['txappid'] ?? ''}'.trim() : '';
    return RiskVerifyInfo(type: type, txAppId: txAppId);
  }

  Future<void> submitRiskVerification(
    String eventId,
    int type,
    String verifyCode,
  ) async {
    final encrypted = aesEncrypt(
      type == 32 ? jsonEncode(<String, String>{'code': verifyCode}) : '{}',
      random: random,
    );
    final body = <String, Object?>{
      'eventid': eventId,
      'userid': 0,
      'platid': 2,
      'v_type': type,
      'wasm': 1,
      'i': '',
      'sid': '',
      'edt': '',
      'pk': rsaRawEncrypt(
        jsonEncode(<String, Object?>{'key': encrypted.sessionKey}),
      ),
      'params': encrypted.cipherHex,
    };
    if (type == 32) {
      body['code'] = verifyCode;
    } else {
      body['verifycode'] = verifyCode;
    }
    await _riskPost(
      hosts.verifyServiceHost,
      '/v4/verify_user_info',
      body,
      extraParams: const <String, Object?>{'clientver': 11510},
    );
  }

  Future<LoginResult> loginBySms(
    String mobile,
    String code, {
    String? selectedUserId,
  }) async {
    final dateTime = _nowMs;
    final encrypted = aesEncrypt(
      jsonEncode(<String, String>{'mobile': mobile, 'code': code}),
      random: random,
    );
    final masked = mobile.length >= 11
        ? '${mobile.substring(0, 2)}*****${mobile.substring(10, 11)}'
        : mobile;
    final device = await _device();
    final body = <String, Object?>{
      'plat': 1,
      'support_multi': 1,
      't1': _liteT1(dateTime),
      't2': _liteT2(device, dateTime),
      'clienttime_ms': dateTime,
      'mobile': masked,
      'key': signParamsKey(dateTime),
      'pk': rsaRawEncrypt(
        jsonEncode(<String, Object?>{
          'clienttime_ms': dateTime,
          'key': encrypted.sessionKey,
        }),
      ).toUpperCase(),
      'params': encrypted.cipherHex,
      'dfid': device.dfid,
      'dev': _devOf(device),
      'gitversion': _gitVersion,
    };
    if (selectedUserId != null && selectedUserId.isNotEmpty) {
      body['userid'] = selectedUserId;
    }
    final json = await _postSigned(
      '${hosts.loginServiceRetryHost}/v7/login_by_verifycode',
      body,
      headers: const <String, String>{
        'support-calm': '1',
        'User-Agent': uaAndroid,
      },
    );
    final data = json['data'];
    final accounts = data is Map ? data['info_list'] : null;
    if ((selectedUserId == null || selectedUserId.isEmpty) &&
        accounts is List &&
        accounts.isNotEmpty) {
      final list = accounts
          .whereType<Map>()
          .map(
            (item) => SmsAccount(
              userid: '${item['userid'] ?? ''}',
              nickname: '${item['nickname'] ?? item['nick_name'] ?? '未命名用户'}',
              avatar: '${item['pic'] ?? item['pic_url'] ?? ''}',
              grade: item['p_grade'] == null
                  ? null
                  : int.tryParse('${item['p_grade']}'),
            ),
          )
          .toList();
      if (list.isNotEmpty) throw AccountSelectionRequired(list);
    }
    if (json['status'] != 1) {
      final error = '${json['error'] ?? ''}'.trim();
      if (error.isNotEmpty) throw AccountHttpException(error);
      final msg = '${json['errmsg'] ?? json['msg'] ?? ''}'.trim();
      final code = '${json['error_code'] ?? ''}'.trim();
      final detail = <String>[
        if (msg.isNotEmpty) msg,
        if (code.isNotEmpty && code != '0') 'errcode=$code',
      ].join(' ');
      throw AccountHttpException(
        detail.isEmpty ? '登录失败：验证码可能过期或无效' : '登录失败：$detail',
      );
    }
    var token = data is Map ? '${data['token'] ?? ''}' : '';
    var userid = data is Map ? '${data['userid'] ?? ''}' : '';
    if (token.isEmpty &&
        data is Map &&
        '${data['secu_params'] ?? ''}'.isNotEmpty) {
      try {
        final raw = aesDecrypt('${data['secu_params']}', encrypted.sessionKey);
        final parsed = jsonDecode(raw);
        if (parsed is Map) {
          token = '${parsed['token'] ?? ''}';
          if ('${parsed['userid'] ?? ''}'.isNotEmpty) {
            userid = '${parsed['userid']}';
          }
        }
      } catch (_) {
        // 解不出来按失败处理。
      }
    }
    if (token.isEmpty) throw const AccountHttpException('登录成功但没拿到 token');
    return LoginResult(
      token: token,
      userid: userid,
      vipType: data is Map ? int.tryParse('${data['vip_type'] ?? ''}') : null,
    );
  }

  // MARK: - token 续期与设备注册

  Future<RefreshedSession> refreshToken(String token, String userid) async {
    final now = _nowMs;
    final device = await _device();
    final p3 = aesEncrypt(
      jsonEncode(<String, Object?>{'clienttime': now ~/ 1000, 'token': token}),
      key: _loginKey,
      iv: _loginIv,
    ).cipherHex;
    final session = aesEncrypt('{}', random: random);
    final pk = rsaRawEncrypt(
      jsonEncode(<String, Object?>{
        'clienttime_ms': now,
        'key': session.sessionKey,
      }),
    );
    final body = <String, Object?>{
      'dfid': device.dfid,
      'p3': p3,
      'plat': 1,
      't1': _liteT1(now),
      't2': _liteT2(device, now),
      't3': 'MCwwLDAsMCwwLDAsMCwwLDA=',
      'pk': pk,
      'params': session.cipherHex,
      'userid': int.tryParse(userid) ?? 0,
      'clienttime_ms': now,
      'dev': _devOf(device),
    };
    final query = <String, Object?>{
      'dfid': device.dfid,
      'mid': device.mid,
      'uuid': '-',
      'appid': appId,
      'clientver': clientVer,
      'clienttime': now ~/ 1000,
    };
    final payload = jsonEncode(body);
    query['signature'] = md5Hex(
      '$androidSalt${sortedParams(query)}$payload$androidSalt',
    );
    final response = await http.postText(
      withQuery('${hosts.loginHost}/v5/login_by_token', query),
      payload,
      headers: <String, String>{
        'User-Agent': uaAndroid,
        'dfid': device.dfid,
        'mid': device.mid,
        'clienttime': '${now ~/ 1000}',
      },
    );
    final json = _expectJson(response, fallback: '续期请求失败');
    if (json['status'] != 1) {
      final detail = <String>[
        '${json['error'] ?? ''}',
        if (json['error_code'] != null) 'errcode=${json['error_code']}',
      ].where((item) => item.isNotEmpty).join(' ');
      throw AccountHttpException('续期没通过${detail.isNotEmpty ? '：$detail' : ''}');
    }
    final data = json['data'] is Map
        ? (json['data'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    var nextToken = '';
    var nextUserid = '${data['userid'] ?? userid}';
    if ('${data['secu_params'] ?? ''}'.isNotEmpty) {
      final plain = aesDecrypt('${data['secu_params']}', session.sessionKey);
      try {
        final parsed = jsonDecode(plain);
        if (parsed is Map) {
          nextToken = '${parsed['token'] ?? ''}';
          if ('${parsed['userid'] ?? ''}'.isNotEmpty) {
            nextUserid = '${parsed['userid']}';
          }
        }
      } catch (_) {
        nextToken = plain.trim();
      }
    }
    if (nextToken.isEmpty) nextToken = '${data['token'] ?? ''}';
    if (nextToken.isEmpty) throw const AccountHttpException('续期返回里没有新 token');
    return RefreshedSession(token: nextToken, userid: nextUserid);
  }

  Future<DeviceIdentity> registerDevice(String token, String userid) async {
    final current = await _device();
    final body = <String, Object?>{
      'availableRamSize': 4983533568,
      'availableRomSize': 48114719,
      'availableSDSize': 48114717,
      'basebandVer': '',
      'batteryLevel': 100,
      'batteryStatus': 3,
      'brand': 'Redmi',
      'buildSerial': 'unknown',
      'device': 'marble',
      'imei': current.mid,
      'imsi': '',
      'manufacturer': 'Xiaomi',
      'uuid': current.mid,
      'accelerometer': false,
      'accelerometerValue': '',
      'gravity': false,
      'gravityValue': '',
      'gyroscope': false,
      'gyroscopeValue': '',
      'light': false,
      'lightValue': '',
      'magnetic': false,
      'magneticValue': '',
      'orientation': false,
      'orientationValue': '',
      'pressure': false,
      'pressureValue': '',
      'step_counter': false,
      'step_counterValue': '',
      'temperature': false,
      'temperatureValue': '',
    };
    final sessionKey = randomChars(
      6,
      random,
      pool: 'abcdefghijklmnopqrstuvwxyz0123456789',
    );
    final digest = md5Hex(sessionKey);
    final keyHex = digest.substring(0, 16);
    final ivHex = digest.substring(16, 32);
    final encrypted = aesEncrypt(
      jsonEncode(body),
      key: keyHex,
      iv: ivHex,
      random: random,
    );
    final payload = base64Encode(<int>[
      for (var i = 0; i < encrypted.cipherHex.length; i += 2)
        int.parse(encrypted.cipherHex.substring(i, i + 2), radix: 16),
    ]);
    final p = rsaEncrypt(
      jsonEncode(<String, Object?>{
        'aes': sessionKey,
        'uid': int.tryParse(userid) ?? 0,
        'token': token,
      }),
      random: random,
    );
    final query = <String, Object?>{
      'dfid': current.dfid,
      'mid': current.mid,
      'uuid': '-',
      'appid': appId,
      'clientver': clientVer,
      'clienttime': _unixNow(),
      'part': 1,
      'platid': 1,
      'p': p,
    };
    query['signature'] = md5Hex(
      '$androidSalt${sortedParams(query)}$payload$androidSalt',
    );
    final response = await http.send(
      withQuery('${hosts.userServiceHost}/risk/v3/r_register_dev', query),
      method: 'POST',
      headers: <String, String>{
        'User-Agent': uaAndroid,
        'Content-Type': 'application/octet-stream',
        'Cookie': 'token=$token; userid=$userid',
      },
      body: utf8.encode(payload),
    );
    if (!response.ok || response.bytes.isEmpty) {
      throw AccountHttpException('设备注册失败 HTTP ${response.status}');
    }
    final plain = aesDecrypt(
      response.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      keyHex,
      iv: ivHex,
    );
    final json = jsonDecode(plain);
    final data = json is Map ? json['data'] : null;
    final dfid = data is Map ? '${data['dfid'] ?? ''}' : '';
    if (json is! Map || json['status'] != 1 || dfid.isEmpty) {
      throw AccountHttpException(
        json is Map && '${json['error'] ?? ''}'.isNotEmpty
            ? '${json['error']}'
            : '设备注册没通过',
      );
    }
    final next = DeviceIdentity(dfid: dfid, mid: current.mid, registered: true);
    await store.setString(kDeviceStorageKey, jsonEncode(next.toJson()));
    _cachedDevice = next;
    return next;
  }

  // MARK: - 登录后：VIP / 资料

  int _parseTime(Object? value) {
    if (value is num && value > 0) {
      return value > 1e12 ? value.toInt() : (value * 1000).toInt();
    }
    if (value is String && value.isNotEmpty) {
      final numeric = double.tryParse(value);
      if (numeric != null && numeric > 0) {
        return numeric > 1e12 ? numeric.toInt() : (numeric * 1000).toInt();
      }
      final parsed = DateTime.tryParse(value.replaceAll('-', '/'));
      if (parsed != null) return parsed.millisecondsSinceEpoch;
      final fallback = DateTime.tryParse(value);
      if (fallback != null) return fallback.millisecondsSinceEpoch;
    }
    return 0;
  }

  List<Map<String, dynamic>> _collectVipNodes(Object? node, [int depth = 0]) {
    if (node == null || depth > 6) return <Map<String, dynamic>>[];
    if (node is List) {
      return node.expand((item) => _collectVipNodes(item, depth + 1)).toList();
    }
    if (node is! Map) return <Map<String, dynamic>>[];
    final obj = node.cast<String, dynamic>();
    final looksLikeVip =
        obj.containsKey('is_vip') ||
        obj.containsKey('is_paid_vip') ||
        obj.containsKey('product_type') ||
        obj.containsKey('vip_type') ||
        obj.containsKey('user_type') ||
        obj.containsKey('user_y_type');
    final nested = <Map<String, dynamic>>[];
    for (final value in obj.values) {
      if (value is Map || value is List) {
        nested.addAll(_collectVipNodes(value, depth + 1));
      }
    }
    return looksLikeVip ? <Map<String, dynamic>>[obj, ...nested] : nested;
  }

  int _bestExpire(Map<String, dynamic> node) {
    final now = _nowMs;
    final values = <int>[];
    node.forEach((key, raw) {
      if (!RegExp(r'time|expire|end', caseSensitive: false).hasMatch(key)) {
        return;
      }
      final value = _parseTime(raw);
      if (value > 0) values.add(value);
    });
    if (values.isEmpty) return 0;
    final future = values.where((value) => value > now).toList();
    if (future.isNotEmpty) return future.reduce(max);
    return values.reduce(max);
  }

  bool _truthy(Object? value) {
    return value == true || value == 1 || value == '1' || value == 'true';
  }

  Future<Map<String, dynamic>> _conceptPost(
    String url,
    Map<String, Object?> bodyObject, {
    Map<String, Object?> extraParams = const <String, Object?>{},
    Map<String, String> extraHeaders = const <String, String>{},
  }) async {
    final device = await _device();
    final body = jsonEncode(bodyObject);
    final params = _conceptQuery(device, extraParams);
    params['signature'] = signSorted(liteSalt, params, body);
    final response = await http.postText(
      withQuery(url, params),
      body,
      headers: <String, String>{
        'User-Agent':
            'Android16-1070-$conceptClientVer-130-0-mobileCallProtocol-wifi',
        'dfid': device.dfid,
        'mid': device.mid,
        'clienttime': '${params['clienttime']}',
        ...extraHeaders,
      },
    );
    return _expectJson(response, fallback: '会员接口请求失败');
  }

  Future<VipInfo> fetchVipInfo(String token, String userid) async {
    final device = await _device();
    final kugouid = userid;
    final useridList = <Object?>[int.tryParse(userid) ?? 0];
    final attempts = <Future<Map<String, dynamic>> Function()>[
      () => _conceptPost(
        '${hosts.gatewayHost}/kugouvip/v1/batch_union_vipinfo',
        <String, Object?>{
          'product_type': 'svip',
          'busi_type': 'concept',
          'useridlist': useridList,
          'get_type': 3,
        },
        extraParams: <String, Object?>{
          'kugouid': kugouid,
          'clienttoken': token,
          'clientappid': liteAppId,
        },
        extraHeaders: <String, String>{'KG-FAKE': kugouid},
      ),
      () => _conceptPost(
        '${hosts.kugouVipHost}/v2/batch_union_vipinfo',
        <String, Object?>{
          'get_type': '2',
          'busi_type': 'concept',
          'useridlist': useridList,
          'kugouid': kugouid,
          'clienttoken': token,
          'clientappid': liteAppId,
        },
      ),
      () async {
        final params = <String, Object?>{
          ..._baseParams(device),
          'busi_type': 'concept',
          'token': token,
          'userid': userid,
        };
        return _getSigned(
          '${hosts.kugouVipHost}/v1/get_union_vip',
          params,
          headers: <String, String>{'Cookie': 'token=$token; userid=$userid'},
        );
      },
    ];

    Map<String, dynamic> data = <String, dynamic>{};
    var lastError = '';
    for (final attempt in attempts) {
      try {
        final json = await attempt();
        final rawData = json['data'];
        if (json['status'] == 1 && rawData is Map && rawData.isNotEmpty) {
          data = rawData.cast<String, dynamic>();
          lastError = '';
          break;
        }
        final code = json['error_code'] ?? json['errcode'];
        lastError =
            <String>[
              '${json['error'] ?? json['msg'] ?? ''}',
              if (code != null) 'errcode=$code',
            ].where((item) => item.isNotEmpty).join(' ') +
            (('${json['error'] ?? json['msg'] ?? ''}'.isEmpty && code == null)
                ? '会员接口返回 status=${json['status'] ?? '-'}'
                : '');
      } catch (error) {
        lastError = '$error';
      }
    }
    if (data.isEmpty && lastError.isNotEmpty) {
      throw AccountHttpException(lastError);
    }

    final nodes = _collectVipNodes(data);
    final conceptNodes = nodes
        .where(
          (node) =>
              node.containsKey('product_type') ||
              node.containsKey('is_paid_vip'),
        )
        .toList();
    final mainNodes = nodes
        .where(
          (node) =>
              !node.containsKey('product_type') &&
              (node.containsKey('vip_type') || node.containsKey('user_type')),
        )
        .toList();
    final activeConcepts = conceptNodes
        .where(
          (node) =>
              _truthy(node['is_vip']) ||
              '${node['product_type'] ?? ''}' == 'svip',
        )
        .toList();
    activeConcepts.sort((a, b) {
      final svip =
          ('${b['product_type'] ?? ''}' == 'svip' ? 1 : 0) -
          ('${a['product_type'] ?? ''}' == 'svip' ? 1 : 0);
      if (svip != 0) return svip;
      return _bestExpire(b).compareTo(_bestExpire(a));
    });
    final activeConcept = activeConcepts.isEmpty ? null : activeConcepts.first;
    final conceptPaid =
        activeConcept != null && _truthy(activeConcept['is_paid_vip']);
    var mainVipType = 0;
    for (final node in mainNodes) {
      final value =
          int.tryParse('${node['vip_type'] ?? node['user_type'] ?? 0}') ?? 0;
      if (value > mainVipType) mainVipType = value;
    }
    final conceptActive = activeConcept != null;
    var expireAt = 0;
    if (conceptActive) {
      expireAt = _bestExpire(activeConcept);
    } else {
      for (final node in mainNodes) {
        final value = _bestExpire(node);
        if (value > expireAt) expireAt = value;
      }
    }
    final vipType = conceptActive ? (conceptPaid ? 2 : 1) : mainVipType;
    const labels = <int, String>{0: '普通用户', 1: 'VIP 会员', 2: '豪华 VIP'};
    final label = conceptActive
        ? (conceptPaid ? '概念版 VIP' : '概念版 VIP（赠送）')
        : labels[mainVipType] ?? (mainVipType > 0 ? '会员' : '普通用户');
    return VipInfo(
      vipType: vipType,
      expireAt: expireAt,
      concept: conceptActive,
      label: label,
    );
  }

  Future<UserProfile> fetchUserInfo(String token, String userid) async {
    final clienttime = _unixNow();
    final body = <String, Object?>{
      'visit_time': clienttime,
      'usertype': 1,
      'p': rsaRawEncrypt(
        jsonEncode(<String, Object?>{'token': token, 'clienttime': clienttime}),
      ).toUpperCase(),
      'userid': int.tryParse(userid) ?? 0,
    };
    final json = await _postSigned(
      '${hosts.userCenterHost}/v3/get_my_info',
      body,
      headers: const <String, String>{'x-router': 'usercenter.kugou.com'},
      params: const <String, Object?>{'plat': 1},
    );
    final data = json['data'] is Map
        ? json['data'] as Map
        : const <String, Object?>{};
    return UserProfile(
      nickname: _firstText(<Object?>[
        data['nickname'],
        data['nick_name'],
        data['username'],
      ]),
      avatar: _firstText(<Object?>[
        data['pic'],
        data['pic_url'],
        data['avatar'],
        data['user_pic'],
      ]),
    );
  }

  String _firstText(List<Object?> values) {
    for (final value in values) {
      final text = '${value ?? ''}'.trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  // MARK: - 云端歌单

  Future<List<CloudPlaylist>> fetchCloudPlaylists(
    String token,
    String userid,
  ) async {
    if (token.isEmpty || userid.isEmpty) {
      throw const AccountHttpException('还没登录酷狗账号');
    }
    final body = <String, Object?>{
      'userid': userid,
      'token': token,
      'total_ver': 979,
      'type': 2,
      'page': 1,
      'pagesize': 100,
    };
    final headers = <String, String>{
      'x-router': 'cloudlist.service.kugou.com',
      'Cookie': 'token=$token; userid=$userid',
    };

    _listsTrace = <String>[];
    List<dynamic>? rows;
    try {
      final json = await _postSigned(
        '${hosts.gatewayHost}/v7/get_all_list',
        body,
        headers: headers,
        params: <String, Object?>{
          'plat': 1,
          'userid': int.tryParse(userid) ?? 0,
          'token': token,
        },
      );
      final data = json['data'];
      final info = data is Map ? data['info'] : null;
      if (json['status'] == 1 && info is List) {
        rows = info;
        _listsTrace.add('概念版 ✓ ${info.length} 个');
      } else {
        final code = json['error_code'] ?? json['errcode'];
        final reason = '${json['error'] ?? json['msg'] ?? ''}';
        final detail =
            'status=${json['status'] ?? '-'}'
            '${code != null ? ' errcode=$code' : ''}'
            '${reason.isNotEmpty ? ' $reason' : ''}';
        _listsTrace.add('概念版 ✗ $detail');
        if (isAuthDeadText(detail)) {
          throw AccountHttpException(detail);
        }
        throw AccountHttpException('账号歌单没读到（$detail）');
      }
    } catch (error) {
      if (_listsTrace.isEmpty) _listsTrace.add('概念版 ✗ $error');
      if (isAuthDeadText('$error')) rethrow;
      if ('$error'.startsWith('账号歌单没读到')) rethrow;
      throw AccountHttpException('账号歌单没读到（${_listsTrace.join('；')}）');
    }
    _listsDiagnostic = jsonEncode(
      rows.whereType<Map>().map((raw) {
        return <String, Object?>{
          'name': raw['name'] ?? raw['listname'],
          'listid': raw['listid'] ?? raw['list_id'],
          'global_collection_id': raw['global_collection_id'],
          'list_create_userid': raw['list_create_userid'],
          'count': raw['count'] ?? raw['song_count'],
        };
      }).toList(),
    );
    final playlists = rows
        .whereType<Map>()
        .map((raw) => _pickCloudList(raw, userid))
        .where((item) => item.listid.isNotEmpty || item.gid.isNotEmpty)
        .toList();
    return playlists;
  }

  CloudPlaylist _pickCloudList(Map<dynamic, dynamic> raw, String userid) {
    final name = _firstText(<Object?>[
      raw['name'],
      raw['listname'],
      raw['list_name'],
    ]);
    final owner = _firstText(<Object?>[
      raw['list_create_userid'],
      raw['userid'],
      raw['create_userid'],
    ]);
    final pic = _firstText(<Object?>[raw['pic'], raw['list_pic'], raw['img']]);
    return CloudPlaylist(
      listid: _firstText(<Object?>[raw['listid'], raw['list_id']]),
      gid: _firstText(<Object?>[raw['global_collection_id'], raw['gid']]),
      name: name.isEmpty ? '未命名歌单' : name,
      count:
          int.tryParse(
            '${raw['count'] ?? raw['song_count'] ?? raw['list_count'] ?? 0}',
          ) ??
          0,
      cover: pic.isEmpty ? null : pic,
      isOwn: owner.isEmpty || owner == userid,
      isLike: name.trim() == '我喜欢',
    );
  }

  List<Map<String, dynamic>> _firstRowArray(Object? data) {
    if (data is! Map) return <Map<String, dynamic>>[];
    final info = data['info'];
    final candidates = <Object?>[
      data['info'],
      data['songs'],
      data['list'],
      data['song_list'],
      info is Map ? info['songs'] : null,
      info is Map ? info['list'] : null,
    ];
    for (final item in candidates) {
      if (item is List && item.isNotEmpty && item.first is Map) {
        return item
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
      }
    }
    return <Map<String, dynamic>>[];
  }

  String _withSize(String url) {
    return url
        .replaceFirst(RegExp(r'^http://'), 'https://')
        .replaceAll('{size}', '480');
  }

  String? _scanImage(Object? node, [int depth = 0]) {
    if (node == null || depth > 3) return null;
    if (node is String) {
      return RegExp(
            r'^https?://.*\.(jpg|jpeg|png|webp)(\?|$)',
            caseSensitive: false,
          ).hasMatch(node)
          ? _withSize(node)
          : null;
    }
    if (node is List) {
      for (final item in node) {
        final hit = _scanImage(item, depth + 1);
        if (hit != null) return hit;
      }
      return null;
    }
    if (node is Map) {
      for (final entry in node.entries) {
        if (!RegExp(
          r'img|cover|pic|image',
          caseSensitive: false,
        ).hasMatch('${entry.key}')) {
          continue;
        }
        final hit = _scanImage(entry.value, depth + 1);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  String? _pickAltHash(
    Map<String, dynamic> raw,
    Map<String, dynamic> audio,
    List<String> keys,
  ) {
    for (final source in <Map<String, dynamic>>[raw, audio]) {
      for (final key in keys) {
        final value = '${source[key] ?? ''}'.trim();
        if (value.length >= 16 && value.replaceAll('0', '').isNotEmpty) {
          return value.toLowerCase();
        }
      }
    }
    return null;
  }

  Track _mapCloudRow(Map<String, dynamic> raw) {
    final audio = raw['audio_info'] is Map
        ? (raw['audio_info'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final hash = '${raw['hash'] ?? audio['hash'] ?? ''}';
    final fileid = '${raw['fileid'] ?? raw['file_id'] ?? ''}';
    final explicitSinger = _firstText(<Object?>[
      raw['singername'],
      raw['singer_name'],
      raw['singer'],
      raw['author_name'],
      raw['artist'],
      audio['singername'],
    ]);
    final filename = '${raw['filename'] ?? audio['filename'] ?? ''}';
    final plainName = _firstText(<Object?>[
      raw['songname'],
      raw['name'],
      audio['songname'],
    ]);
    final parsed = _splitTitle(
      _stripExt(plainName.isNotEmpty ? plainName : filename),
      explicitSinger,
    );
    final hasDash = RegExp(r'\s+[-–—]\s+').hasMatch(plainName);
    final title = plainName.isNotEmpty && !hasDash
        ? _stripExt(plainName)
        : parsed.$1;
    final singer = explicitSinger.isNotEmpty ? explicitSinger : parsed.$2;
    final durationRaw =
        int.tryParse(
          '${raw['duration'] ?? raw['timelen'] ?? audio['duration'] ?? 0}',
        ) ??
        0;
    var addedAt =
        int.tryParse(
          '${raw['collecttime'] ?? raw['collect_time'] ?? raw['addtime'] ?? ''}',
        ) ??
        0;
    if (addedAt > 100000000000) addedAt ~/= 1000;
    final albumInfo = raw['album_info'] is Map
        ? (raw['album_info'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final trans = raw['trans_param'] is Map
        ? (raw['trans_param'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final cover =
        _scanImage(raw['cover']) ??
        _scanImage(raw['img']) ??
        _scanImage(trans['union_cover']) ??
        _scanImage(trans['album_image']) ??
        _scanImage(albumInfo['image']) ??
        _scanImage(raw);
    final album = _firstText(<Object?>[
      raw['album_name'],
      raw['albumname'],
      albumInfo['album_name'],
    ]);
    final tracker = raw['tracker_info'] is Map
        ? (raw['tracker_info'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final trackerAuth = '${tracker['auth'] ?? ''}'.trim();
    final trackerOpen = int.tryParse('${tracker['open_time'] ?? '0'}') ?? 0;
    final trackerModule = int.tryParse('${tracker['module_id'] ?? '0'}') ?? 0;
    final authTicket = trackerAuth.isNotEmpty && trackerOpen > 0
        ? KugouAuthTicket(
            auth: trackerAuth,
            openTime: trackerOpen,
            moduleId: trackerModule > 0 ? trackerModule : 51,
          )
        : null;
    return Track(
      id: 'kugou:$hash',
      source: MusicSource.kugou,
      title: title.isNotEmpty ? title : filename,
      artist: singer.isNotEmpty ? singer : '未知歌手',
      ref: hash,
      album: album.isEmpty ? null : album,
      cover: cover,
      duration: durationRaw > 10000
          ? durationRaw / 1000
          : durationRaw.toDouble(),
      vip:
          int.tryParse('${raw['privilege'] ?? 0}') == 10 ||
          (int.tryParse('${raw['pay_type'] ?? 0}') ?? 0) > 0,
      cloudAudioId: int.tryParse(
        '${raw['mixsongid'] ?? raw['album_audio_id'] ?? audio['album_audio_id'] ?? 0}',
      ),
      cloudFileid: fileid.isEmpty ? null : fileid,
      kugouAuthTicket: authTicket,
      kugouHqHash: _pickAltHash(raw, audio, const <String>[
        'hash_320',
        'hash320',
        'hqhash',
        'hq_hash',
        'HQFileHash',
        'hqfilehash',
      ]),
      kugouSqHash: _pickAltHash(raw, audio, const <String>[
        'hash_flac',
        'hashflac',
        'sqhash',
        'sq_hash',
        'SQFileHash',
        'sqfilehash',
      ]),
      addedAt: addedAt > 0 ? addedAt : null,
    );
  }

  String _stripExt(String text) {
    return text
        .replaceFirst(
          RegExp(r'\.(mp3|flac|m4a|aac|wav|ape|ogg)$', caseSensitive: false),
          '',
        )
        .trim();
  }

  (String, String) _splitTitle(String raw, String singer) {
    final text = raw.trim();
    final parts = text.split(RegExp(r'\s+[-–—]\s+'));
    if (parts.length < 2) return (text, '');
    final left = parts.first.trim();
    final right = parts.sublist(1).join(' - ').trim();
    final name = singer.trim();
    if (name.isEmpty) return (right, left);
    final singers = name
        .split(RegExp(r'[、/ ,&]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty);
    final leftIsSinger = singers.any(
      (item) => left == item || left.contains(item),
    );
    final rightIsSinger = singers.any(
      (item) => right == item || right.contains(item),
    );
    if (leftIsSinger && !rightIsSinger) return (right, left);
    if (rightIsSinger && !leftIsSinger) return (left, right);
    return (right, left);
  }

  Future<List<Track>> fetchCloudTracks(
    String token,
    String userid,
    CloudPlaylist list, {
    int page = 1,
    int pageSize = 300,
  }) async {
    final headers = <String, String>{
      'x-router': 'cloudlist.service.kugou.com',
      'Cookie': 'token=$token; userid=$userid',
    };
    if (list.listid.isNotEmpty) {
      try {
        final body = <String, Object?>{
          'listid': int.tryParse(list.listid) ?? list.listid,
          'userid': userid,
          'type': 0,
          'page': page,
          'pagesize': pageSize,
          'area_code': 1,
          'allplatform': 1,
          'show_cover': 1,
          'token': token,
        };
        final json = await _postSigned(
          '${hosts.gatewayHost}/v4/get_list_all_file_v3',
          body,
          headers: headers,
        );
        final rows = _firstRowArray(json['data']);
        final tracks = rows
            .map(_mapCloudRow)
            .where((track) => track.ref.isNotEmpty)
            .toList();
        if (tracks.isNotEmpty) return tracks;
      } catch (_) {
        // 换 nofilt 路径再试。
      }
    }
    final gids = <String>[
      if (list.gid.isNotEmpty) list.gid,
      if (list.listid.isNotEmpty) 'collection_3_${userid}_${list.listid}_0',
    ];
    final device = await _device();
    for (final gid in gids) {
      try {
        final params = <String, Object?>{
          ..._baseParams(device),
          'area_code': 1,
          'begin_idx': (page - 1) * pageSize,
          'plat': 1,
          'type': 1,
          'mode': 1,
          'personal_switch': 1,
          'extend_fields': 'abtags,hot_cmt,popularization',
          'pagesize': pageSize,
          'global_collection_id': gid,
          'token': token,
          'userid': userid,
        };
        final json = await _getSigned(
          '${hosts.gatewayHost}/pubsongs/v2/get_other_list_file_nofilt',
          params,
          headers: headers,
        );
        final rows = _firstRowArray(json['data']);
        final tracks = rows
            .map(_mapCloudRow)
            .where((track) => track.ref.isNotEmpty)
            .toList();
        if (tracks.isNotEmpty) return tracks;
      } catch (_) {
        // 试下一个 gid。
      }
    }
    return const <Track>[];
  }

  void _ensureOk(Map<String, dynamic>? json, String what) {
    if (json == null) throw AccountHttpException('$what失败：没有回包');
    if (json['status'] == 1 || json['error_code'] == 0) return;
    final detail = _firstText(<Object?>[json['error'], json['msg']]);
    final code = json['error_code'];
    throw AccountHttpException(
      '$what失败${code != null ? '（$code）' : ''}${detail.isNotEmpty ? '：$detail' : ''}',
    );
  }

  Future<void> addSongsToCloudList(
    String token,
    String userid,
    String listid,
    List<CloudUploadSong> songs,
  ) async {
    if (songs.isEmpty) return;
    final body = <String, Object?>{
      'userid': userid,
      'token': token,
      'listid': int.tryParse(listid) ?? listid,
      'list_ver': 0,
      'type': 0,
      'slow_upload': 1,
      'scene': 'false;null',
      'data': songs
          .map(
            (song) => <String, Object?>{
              'number': 1,
              'name': song.name,
              'hash': song.hash,
              'size': 0,
              'sort': 0,
              'timelen': 0,
              'bitrate': 0,
              'album_id': song.albumId ?? 0,
              'mixsongid': song.mixsongid ?? 0,
            },
          )
          .toList(),
    };
    final json = await _postSigned(
      '${hosts.gatewayHost}/cloudlist.service/v6/add_song',
      body,
      params: <String, Object?>{
        'last_time': _unixNow(),
        'last_area': 'gztx',
        'userid': int.tryParse(userid) ?? 0,
        'token': token,
      },
    );
    _ensureOk(json, '往歌单加歌');
  }

  Future<void> removeSongsFromCloudList(
    String token,
    String userid,
    String listid,
    List<String> fileids,
  ) async {
    if (fileids.isEmpty) return;
    final body = <String, Object?>{
      'listid': int.tryParse(listid) ?? listid,
      'userid': userid,
      'data': fileids
          .map(
            (fileid) => <String, Object?>{
              'fileid': int.tryParse(fileid) ?? fileid,
            },
          )
          .toList(),
      'type': 0,
      'token': token,
      'list_ver': 0,
    };
    final json = await _postSigned(
      '${hosts.gatewayHost}/v4/delete_songs',
      body,
      headers: <String, String>{
        'x-router': 'cloudlist.service.kugou.com',
        'Cookie': 'token=$token; userid=$userid',
      },
    );
    _ensureOk(json, '从歌单移除');
  }

  Future<CloudPlaylist> createCloudPlaylist(
    String token,
    String userid,
    String name,
  ) async {
    final body = <String, Object?>{
      'userid': userid,
      'token': token,
      'total_ver': 0,
      'name': name,
      'type': 0,
      'source': 1,
      'is_pri': 0,
      'list_create_userid': userid,
      'list_create_listid': 0,
      'list_create_gid': '',
      'from_shupinmv': 0,
    };
    final json = await _postSigned(
      '${hosts.gatewayHost}/cloudlist.service/v5/add_list',
      body,
      params: <String, Object?>{
        'last_time': _unixNow(),
        'last_area': 'gztx',
        'userid': int.tryParse(userid) ?? 0,
        'token': token,
      },
    );
    _ensureOk(json, '新建歌单');
    final data = json['data'] is Map
        ? (json['data'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    return CloudPlaylist(
      listid: _firstText(<Object?>[data['listid'], data['list_id']]),
      gid: _firstText(<Object?>[data['global_collection_id'], data['gid']]),
      name: name,
      count: 0,
      isOwn: true,
      isLike: false,
    );
  }

  // MARK: - 每日推荐 / 私人 FM / 风格卡

  List<Track> _songsFrom(Object? json) {
    final rows = _findSongArray(json);
    final tracks = <Track>[];
    for (final row in rows) {
      final track = _toRecommendTrack(row);
      if (track != null) tracks.add(track);
    }
    return tracks;
  }

  List<Map<String, dynamic>> _findSongArray(Object? node, [int depth = 0]) {
    if (node == null || depth > 4) return <Map<String, dynamic>>[];
    if (node is List) {
      final rows = node
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      if (rows.isEmpty) return rows;
      if (rows.any(
        (row) =>
            row['hash'] != null ||
            row['FileHash'] != null ||
            row['file_hash'] != null,
      )) {
        return rows;
      }
      for (final child in rows) {
        final hit = _findSongArray(child, depth + 1);
        if (hit.isNotEmpty) return hit;
      }
      return <Map<String, dynamic>>[];
    }
    if (node is Map) {
      for (final value in node.values) {
        final hit = _findSongArray(value, depth + 1);
        if (hit.isNotEmpty) return hit;
      }
    }
    return <Map<String, dynamic>>[];
  }

  Track? _toRecommendTrack(Map<String, dynamic> raw) {
    String text(Object? value) => value is String ? value.trim() : '';
    int? numValue(Object? value) {
      final n = num.tryParse('${value ?? ''}') ?? 0;
      return n > 0 ? n.toInt() : null;
    }

    final hash = text(raw['hash']).isNotEmpty
        ? text(raw['hash']).toLowerCase()
        : text(raw['FileHash']).isNotEmpty
        ? text(raw['FileHash']).toLowerCase()
        : text(raw['file_hash']).toLowerCase();
    if (hash.isEmpty) return null;
    final title = _firstText(<Object?>[
      raw['songname'],
      raw['name'],
      raw['song_name'],
      raw['audio_name'],
    ]);
    final singers = raw['singerinfo'] is List
        ? (raw['singerinfo'] as List)
              .whereType<Map>()
              .map(
                (item) => text(item['name']).isNotEmpty
                    ? text(item['name'])
                    : text(item['singername']),
              )
              .where((item) => item.isNotEmpty)
              .join('、')
        : '';
    final artist = _firstText(<Object?>[
      raw['singername'],
      raw['author_name'],
      raw['singer_name'],
      raw['singer'],
      singers,
    ]);
    var resolvedTitle = title;
    var resolvedArtist = artist;
    if (resolvedTitle.isEmpty) {
      final filename = _stripExt(
        _firstText(<Object?>[raw['filename'], raw['file_name']]),
      );
      final parts = filename.split(RegExp(r'\s+[-–—]\s+'));
      if (parts.length >= 2) {
        resolvedTitle = parts.sublist(1).join(' - ');
        if (resolvedArtist.isEmpty) resolvedArtist = parts.first;
      } else {
        resolvedTitle = filename;
      }
    }
    if (resolvedTitle.isEmpty) return null;
    final seconds =
        numValue(raw['timelen']) ??
        numValue(raw['time_length']) ??
        numValue(raw['duration']) ??
        numValue(raw['duration_s']);
    final trans = raw['trans_param'] is Map
        ? raw['trans_param'] as Map
        : const <String, Object?>{};
    final cover = _firstText(
      <Object?>[
        raw['sizable_cover'],
        raw['album_sizable_cover'],
        raw['img'],
        raw['cover'],
        raw['album_img'],
        raw['Image'],
        trans['union_cover'],
        trans['album_image'],
      ],
    ).replaceAll('{size}', '480').replaceFirst(RegExp(r'^http://'), 'https://');
    final payType =
        int.tryParse(
          '${raw['pay_type'] ?? raw['paytype'] ?? raw['PayType'] ?? 0}',
        ) ??
        0;
    final tracker = raw['tracker_info'] is Map
        ? (raw['tracker_info'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final trackerAuth = '${tracker['auth'] ?? ''}'.trim();
    final trackerOpen = int.tryParse('${tracker['open_time'] ?? '0'}') ?? 0;
    final trackerModule = int.tryParse('${tracker['module_id'] ?? '0'}') ?? 0;
    final authTicket = trackerAuth.isNotEmpty && trackerOpen > 0
        ? KugouAuthTicket(
            auth: trackerAuth,
            openTime: trackerOpen,
            moduleId: trackerModule > 0 ? trackerModule : 51,
          )
        : null;
    final audioId =
        numValue(raw['album_audio_id']) ??
        numValue(raw['mixsongid']) ??
        numValue(raw['audio_id']) ??
        numValue(raw['EMixSongID']);
    final double? secondsValue = seconds == null
        ? null
        : (seconds > 10000 ? seconds / 1000 : seconds).toDouble();
    return Track(
      id: 'kugou:$hash',
      source: MusicSource.kugou,
      title: resolvedTitle.replaceFirst(
        RegExp(r'\.(mp3|flac|m4a|aac)$', caseSensitive: false),
        '',
      ),
      artist: resolvedArtist.isEmpty ? '未知歌手' : resolvedArtist,
      ref: hash,
      album:
          _firstText(<Object?>[
            raw['album_name'],
            raw['albumname'],
            raw['AlbumName'],
          ]).isEmpty
          ? null
          : _firstText(<Object?>[
              raw['album_name'],
              raw['albumname'],
              raw['AlbumName'],
            ]),
      cover: cover.isEmpty ? null : cover,
      duration: secondsValue,
      vip: payType == 3,
      cloudAudioId: audioId,
      kugouAuthTicket: authTicket,
      kugouHqHash: _pickAltHash(
        raw,
        raw['audio_info'] is Map
            ? (raw['audio_info'] as Map).cast<String, dynamic>()
            : const <String, dynamic>{},
        const <String>[
          'hash_320',
          'hash320',
          'hqhash',
          'hq_hash',
          'HQFileHash',
          'hqfilehash',
        ],
      ),
      kugouSqHash: _pickAltHash(
        raw,
        raw['audio_info'] is Map
            ? (raw['audio_info'] as Map).cast<String, dynamic>()
            : const <String, dynamic>{},
        const <String>[
          'hash_flac',
          'hashflac',
          'sqhash',
          'sq_hash',
          'SQFileHash',
          'sqfilehash',
        ],
      ),
    );
  }

  Future<Map<String, dynamic>> _postGateway(
    String path,
    String router,
    Map<String, Object?> body, {
    Map<String, Object?> extra = const <String, Object?>{},
  }) async {
    return _postSigned(
      '${hosts.gatewayHost}$path',
      body,
      headers: <String, String>{if (router.isNotEmpty) 'x-router': router},
      params: extra,
    );
  }

  Future<List<Track>> fetchDailyRecommend(String token, String userid) async {
    final json = await _postGateway(
      '/everyday_song_recommend',
      'everydayrec.service.kugou.com',
      <String, Object?>{
        'platform': 'android',
        'userid': userid,
        'clienttime': _unixNow(),
      },
    );
    return _songsFrom(json);
  }

  Future<List<Track>> fetchPersonalFm(
    String token,
    String userid, {
    String action = 'login',
    String? feedbackHash,
    double feedbackPlaytime = 0,
    bool feedbackOverplay = false,
    bool feedbackGarbage = false,
    int? feedbackSongId,
    int remain = 0,
    String mode = 'normal',
  }) async {
    final clienttime = _unixNow();
    final device = await _device();
    final hasFeedback = feedbackHash != null && feedbackHash.isNotEmpty;
    final body = <String, Object?>{
      'userid': int.tryParse(userid) ?? 0,
      'appid': liteAppId,
      'clienttime': '$clienttime',
      'mid': device.mid,
      'action': hasFeedback ? (feedbackGarbage ? 'garbage' : 'play') : action,
      'recommend_source_locked': 0,
      'song_pool_id': 0,
      'callerid': 0,
      'm_type': 0,
      'platform': 'android',
      'area_code': 1,
      'mode': mode,
      'playlist_ver': 2,
      'vip_type': 0,
      'vip_flags': 0,
      'remain_songcnt': max(0, remain),
      'clientver': conceptClientVer,
      'key': md5Hex('$liteAppId$liteSalt$conceptClientVer$clienttime'),
      'fakem': 'ca981cfc583a4c37f28d2d49000013c16a0a',
      'token': token,
    };
    if (hasFeedback) {
      body['hash'] = feedbackHash.toLowerCase();
      body['songid'] = '${feedbackSongId ?? 0}';
      body['playtime'] = max(0, feedbackPlaytime.round());
      if (feedbackOverplay) body['is_overplay'] = 1;
      if (_curFmMark.isNotEmpty) body['cur_mark'] = _curFmMark;
    }
    final json = await _postSigned(
      '${hosts.gatewayHost}/persnfm.service/v2/personal_recommend',
      body,
      headers: <String, String>{'Cookie': 'token=$token; userid=$userid'},
      appid: liteAppId,
      clientver: conceptClientVer,
      salt: liteSalt,
      ua: 'Android16-1070-$conceptClientVer-130-0-mobileCallProtocol-wifi',
    );
    final data = json['data'];
    if (data is Map && '${data['cur_mark'] ?? ''}'.isNotEmpty) {
      _curFmMark = '${data['cur_mark']}';
    }
    return _songsFrom(json);
  }

  // MARK: - 内容黑名单（官方「不喜欢」账号同步）

  /// 内容黑名单管理（默认）场景；猜你喜欢=474、每日推荐=18、主题歌单=30。
  static const int dislikeModuleId = 473;

  String _dislikeProof(String token, int clienttime) {
    // 官方要求 p 只含 clienttime 与 token，裸 RSA（无填充）转 256 位小写 hex。
    return rsaRawEncrypt(
      jsonEncode(<String, Object?>{'clienttime': clienttime, 'token': token}),
    );
  }

  void _expectDislikeOk(Map<String, dynamic> json, String fallback) {
    final status = int.tryParse('${json['status'] ?? ''}') ?? 0;
    if (status == 1) return;
    final message =
        '${json['error_message'] ?? json['message'] ?? json['errmsg'] ?? ''}'
            .trim();
    final code = json['error_code'] ?? json['status'];
    throw AccountHttpException(
      message.isEmpty ? '$fallback（错误码 $code）' : '$fallback：$message',
    );
  }

  /// 添加/移除官方账号内容黑名单里的歌曲。
  Future<void> editAccountDislikes(
    String token,
    String userid, {
    required bool add,
    required List<({String hash, String name, String mixsongid})> items,
    int moduleId = dislikeModuleId,
  }) async {
    final valid = items
        .where((item) => item.hash.trim().isNotEmpty)
        .toList(growable: false);
    if (valid.isEmpty) {
      throw const AccountHttpException('缺少酷狗歌曲 hash，无法同步到账号');
    }
    final clienttime = _unixNow();
    final body = <String, Object?>{
      'userid': int.tryParse(userid) ?? 0,
      'source': 3,
      'label': 'song',
      'items': valid
          .map(
            (item) => <String, Object?>{
              'k': item.hash.trim().toLowerCase(),
              'v': jsonEncode(<String, Object?>{
                'n': item.name,
                'm': item.mixsongid,
                't': '$clienttime',
              }),
            },
          )
          .toList(growable: false),
      'action': add ? 'add' : 'delete',
      'p': _dislikeProof(token, clienttime),
    };
    final json = await _postSigned(
      '${hosts.relationUserHost}/v1/edit_list_items',
      body,
      params: <String, Object?>{
        'token': token,
        'userid': int.tryParse(userid) ?? userid,
      },
      headers: <String, String>{
        'Cookie': 'token=$token; userid=$userid',
        'KG-TID': '$moduleId',
      },
    );
    _expectDislikeOk(json, add ? '加入不喜欢失败' : '取消不喜欢失败');
  }

  /// 拉取官方账号内容黑名单里的所有歌曲（分页，单页上限 500）。
  Future<List<DislikedTrack>> fetchAccountDislikes(
    String token,
    String userid, {
    int pageSize = 500,
    int moduleId = dislikeModuleId,
  }) async {
    final rows = <DislikedTrack>[];
    final seen = <String>{};
    final limit = pageSize.clamp(1, 500);
    var total = -1;
    for (var page = 1; page <= 20; page++) {
      final clienttime = _unixNow();
      final body = <String, Object?>{
        'userid': int.tryParse(userid) ?? 0,
        'source': 3,
        'label': 'song',
        'p': _dislikeProof(token, clienttime),
        'page': page,
        'pagesize': limit,
      };
      final json = await _postSigned(
        '${hosts.relationUserHost}/v2/get_list_items',
        body,
        params: <String, Object?>{
          'token': token,
          'userid': int.tryParse(userid) ?? userid,
        },
        headers: <String, String>{
          'Cookie': 'token=$token; userid=$userid',
          'KG-TID': '$moduleId',
        },
      );
      _expectDislikeOk(json, '读取不喜欢列表失败');
      final data = json['data'];
      final rawRows = _dislikeRows(data);
      if (total < 0 && data is Map) {
        final rawTotal = data['total'] ?? data['count'] ?? data['total_count'];
        total = rawTotal is num
            ? rawTotal.toInt()
            : int.tryParse('${rawTotal ?? ''}') ?? -1;
      }
      for (final raw in rawRows) {
        final entry = _parseDislikeRow(raw);
        if (entry == null) continue;
        if (entry.ref.isNotEmpty && !seen.add(entry.ref)) continue;
        rows.add(entry);
      }
      if (rawRows.length < limit) break;
      if (total >= 0 && rows.length >= total) break;
    }
    return rows;
  }

  List<Map> _dislikeRows(Object? data) {
    if (data is List) return data.whereType<Map>().toList(growable: false);
    if (data is Map) {
      for (final key in const <String>[
        'info',
        'list',
        'songs',
        'items',
        'rows',
      ]) {
        final value = data[key];
        if (value is List) {
          return value.whereType<Map>().toList(growable: false);
        }
      }
      final nested = data['data'];
      if (nested is List) {
        return nested.whereType<Map>().toList(growable: false);
      }
      if (nested is Map) return _dislikeRows(nested);
    }
    return const <Map>[];
  }

  DislikedTrack? _parseDislikeRow(Map raw) {
    final hash = '${raw['song_k'] ?? raw['k'] ?? raw['hash'] ?? ''}'.trim();
    final valueRaw = raw['song_v'] ?? raw['v'] ?? raw['value'];
    var value = const <String, dynamic>{};
    if (valueRaw is Map) {
      value = valueRaw.cast<String, dynamic>();
    } else if (valueRaw is String && valueRaw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(valueRaw);
        if (decoded is Map) value = decoded.cast<String, dynamic>();
      } catch (_) {
        value = <String, dynamic>{'n': valueRaw};
      }
    }
    final name = '${value['n'] ?? ''}'.trim();
    if (hash.isEmpty && name.isEmpty) return null;
    return DislikedTrack.fromOfficial(
      ref: hash,
      name: name,
      mixsongid: '${value['m'] ?? ''}',
      atSeconds: '${value['t'] ?? raw['t'] ?? ''}',
    );
  }

  Future<List<Track>> fetchStyleCard(
    String token,
    String userid,
    int cardId,
  ) async {
    final clienttime = _nowMs;
    const fakem = '60f7ebf1f812edbac3c63a7310001701760f';
    final device = await _device();
    final body = <String, Object?>{
      'appid': appId,
      'clientver': clientVer,
      'platform': 'android',
      'clienttime': clienttime,
      'userid': int.tryParse(userid) ?? 0,
      'key': signParamsKey(clienttime),
      'fakem': fakem,
      'area_code': 1,
      'mid': device.mid,
      'uuid': '-',
      'client_playlist': <Object?>[],
      'u_info': 'a0c35cd40af564444b5584c2754dedec',
    };
    final json = await _postGateway(
      '/singlecardrec.service/v1/single_card_recommend',
      '',
      body,
      extra: <String, Object?>{
        'card_id': cardId,
        'fakem': fakem,
        'area_code': 1,
        'platform': 'ios',
      },
    );
    return _songsFrom(json);
  }

  // MARK: - 概念版每日 VIP 领取

  Future<DailyVipResult> claimDailyVip(String token, String userid) async {
    final beijing = _now().toUtc().add(const Duration(hours: 8));
    final day =
        '${beijing.year}-${beijing.month.toString().padLeft(2, '0')}-${beijing.day.toString().padLeft(2, '0')}';
    final claimedProfile = await _youthRequest(
      '/youth/v1/recharge/receive_vip_listen_song',
      token,
      userid,
      <String, Object?>{'source_id': 90139, 'receive_day': day},
    );
    try {
      await _youthPost(
        '/youth/v1/listen_song/upgrade_vip_reward',
        token,
        userid,
        <String, Object?>{'kugouid': int.tryParse(userid) ?? 0, 'ad_type': 1},
        claimedProfile['profile']! as Map<String, Object?>,
      );
      return const DailyVipResult(
        upgraded: true,
        message: '领取并升级成功，获得 1 天概念版 VIP',
      );
    } catch (error) {
      return DailyVipResult(
        upgraded: false,
        message: '畅听 VIP 已领取，概念版升级失败：$error',
      );
    }
  }

  Future<Map<String, Object?>> _youthRequest(
    String path,
    String token,
    String userid,
    Map<String, Object?> extra,
  ) async {
    const profiles = <Map<String, Object?>>[
      {'appid': liteAppId, 'clientver': liteClientVer, 'salt': liteSalt},
    ];
    Object? lastError;
    for (final profile in profiles) {
      try {
        final json = await _youthPost(path, token, userid, extra, profile);
        return <String, Object?>{'profile': profile, 'json': json};
      } catch (error) {
        lastError = error;
        final code = error is _YouthError ? error.code : 0;
        if (code != 51002 && code != 20018) rethrow;
      }
    }
    if (lastError is _YouthError &&
        (lastError.code == 51002 || lastError.code == 20018)) {
      throw const AccountHttpException('领取接口未识别登录状态：请退出后重新登录酷狗概念版账号');
    }
    throw AccountHttpException('$lastError');
  }

  Future<Map<String, dynamic>> _youthPost(
    String path,
    String token,
    String userid,
    Map<String, Object?> extra,
    Map<String, Object?> profile,
  ) async {
    final device = await _device();
    final mid = BigInt.parse(md5Hex(device.mid), radix: 16).toString();
    final clienttime = _unixNow();
    final params = <String, Object?>{
      'dfid': device.dfid,
      'mid': mid,
      'uuid': '-',
      'appid': profile['appid'],
      'clientver': profile['clientver'],
      'clienttime': clienttime,
      'token': token,
      'userid': userid,
      ...extra,
    };
    params['signature'] = signSorted('${profile['salt']}', params);
    final response = await http.postText(
      withQuery('${hosts.gatewayHost}$path', params),
      '',
      headers: <String, String>{
        'User-Agent': uaDiscovery,
        'content-type': 'application/x-www-form-urlencoded',
        'Cookie':
            'token=$token; userid=$userid; dfid=${device.dfid}; KUGOU_API_MID=$mid',
        'dfid': device.dfid,
        'mid': mid,
        'clienttime': '$clienttime',
        'kg-rc': '1',
        'kg-thash': '5d816a0',
        'kg-rec': '1',
        'kg-rf': 'B9EDA08A64250DEFFBCADDEE00F8F25F',
      },
    );
    final json = _expectJson(response, fallback: '领取 VIP 失败');
    final code = int.tryParse('${json['error_code'] ?? 0}') ?? 0;
    if (json['status'] != 1 || code != 0) {
      final message = code == 131001
          ? '今天已经领取过了'
          : code == 20028
          ? '当前账号风控，请前往酷狗概念版手机端领取'
          : code == 51002 || code == 20018
          ? '领取接口未识别登录状态（$code）'
          : _firstText(<Object?>[json['error_msg'], json['msg']]).isNotEmpty
          ? _firstText(<Object?>[json['error_msg'], json['msg']])
          : '领取 VIP 失败${code != 0 ? '（$code）' : ''}';
      throw _YouthError(code, message);
    }
    return json;
  }
}

class _YouthError implements Exception {
  const _YouthError(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => message;
}

/// 供测试与本地诊断使用：md5 辅助（避免直接引 crypto）。
String accountMd5(String input) =>
    crypto.md5.convert(utf8.encode(input)).toString();
