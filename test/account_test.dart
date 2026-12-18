import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/account/account_controller.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/data/account_crypto.dart';
import 'package:kesong/features/account/data/account_http.dart';
import 'package:kesong/features/account/data/account_repository.dart';
import 'package:kesong/features/account/data/kugou_account_api.dart';
import 'package:kesong/features/account/data/secure_session_store.dart';
import 'package:kesong/features/account/fm_controller.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/player/data/device_identity.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/player/models/disliked_track.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';

import 'support/fakes.dart';

class _Call {
  _Call(this.url, this.method, this.headers, this.body);
  final String url;
  final String method;
  final Map<String, String> headers;
  final String body;
}

class _FakeHttp extends AccountHttp {
  _FakeHttp(this.handler);
  FutureOr<AccountHttpResponse> Function(_Call call) handler;
  final List<_Call> calls = <_Call>[];

  @override
  Future<AccountHttpResponse> send(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    List<int>? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final call = _Call(
      url,
      method,
      headers,
      body == null ? '' : utf8.decode(body),
    );
    calls.add(call);
    return handler(call);
  }
}

AccountHttpResponse _json(
  Object data, {
  int status = 200,
  Map<String, String> headers = const <String, String>{},
}) {
  final text = data is String ? data : jsonEncode(data);
  return AccountHttpResponse(
    status: status,
    text: text,
    bytes: utf8.encode(text),
    headers: headers,
  );
}

Track _track(
  String id,
  String title,
  String artist,
  int seconds, {
  String? ref,
}) {
  return Track(
    id: id,
    source: MusicSource.kugou,
    title: title,
    artist: artist,
    ref: ref ?? id,
    duration: seconds.toDouble(),
  );
}

const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M/wHwAF/gL+Xw1vAAAAAElFTkSuQmCC';

/// 可控的假接口：仓库与控制器测试只关心业务逻辑。
class _FakeApi extends KugouAccountApi {
  _FakeApi({KeyValueStore? store, super.now, AccountHttp? http})
    : super(
        http: http ?? _FakeHttp((_) => _json(<String, Object?>{})),
        store: store ?? MemoryKeyValueStore(),
      ) {
    // 测试夹具默认是「已按酷狗概念版登录」的账号。
    this.store.setString(
      AccountRepository.loginIdentityKey,
      AccountRepository.loginIdentityConcept,
    );
  }

  int refreshCalls = 0;
  int registerCalls = 0;
  int vipCalls = 0;
  int cloudCalls = 0;
  int dailyCalls = 0;
  int fmCalls = 0;
  int styleCalls = 0;
  bool failRefresh = false;
  bool failCloud = false;
  bool failDaily = false;
  bool deadToken = false;
  String refreshedToken = 'tok_new_12345678';
  Duration refreshDelay = Duration.zero;
  List<String> registeredTokens = <String>[];

  @override
  Future<RefreshedSession> refreshToken(String token, String userid) async {
    refreshCalls++;
    if (refreshDelay > Duration.zero) await Future<void>.delayed(refreshDelay);
    if (failRefresh || deadToken) {
      throw const AccountHttpException('续期没通过');
    }
    return RefreshedSession(token: refreshedToken, userid: userid);
  }

  @override
  Future<DeviceIdentity> registerDevice(String token, String userid) async {
    registerCalls++;
    registeredTokens.add(token);
    const next = DeviceIdentity(
      dfid: 'dfid_registered',
      mid: 'mid-1',
      registered: true,
    );
    store.setString('moe.device.v1', jsonEncode(next.toJson()));
    return next;
  }

  @override
  Future<VipInfo> fetchVipInfo(String token, String userid) async {
    vipCalls++;
    if (deadToken) throw const AccountHttpException('登录信息失效(20017)');
    return VipInfo(
      vipType: 2,
      expireAt: 4102444800000,
      concept: false,
      label: '豪华 VIP',
    );
  }

  @override
  Future<UserProfile> fetchUserInfo(String token, String userid) async {
    return UserProfile(nickname: '小萌', avatar: 'https://example.com/a.png');
  }

  @override
  Future<List<CloudPlaylist>> fetchCloudPlaylists(
    String token,
    String userid,
  ) async {
    cloudCalls++;
    if (failCloud) throw const AccountHttpException('账号歌单没读到');
    return const <CloudPlaylist>[
      CloudPlaylist(
        listid: '1',
        gid: 'g1',
        name: '我喜欢的音乐',
        count: 2,
        cover: '',
        isOwn: true,
        isLike: true,
      ),
      CloudPlaylist(
        listid: '2',
        gid: 'g2',
        name: '通勤',
        count: 1,
        cover: '',
        isOwn: true,
        isLike: false,
      ),
    ];
  }

  @override
  Future<List<Track>> fetchCloudTracks(
    String token,
    String userid,
    CloudPlaylist list, {
    int page = 1,
    int pageSize = 100,
  }) async {
    return <Track>[
      _track('c1', '夜曲', '周杰伦', 226),
      _track('c2', '稻香', '周杰伦', 223),
    ];
  }

  @override
  Future<List<Track>> fetchDailyRecommend(String token, String userid) async {
    dailyCalls++;
    if (failDaily) throw const AccountHttpException('每日推荐接口异常');
    return <Track>[_track('d1', '晴天', '周杰伦', 269)];
  }

  final List<int> fmRemains = <int>[];
  int fmPerCall = 2;
  final List<({String action, String? hash, bool garbage, int remain})>
  fmReports = <({String action, String? hash, bool garbage, int remain})>[];
  final List<
    ({bool add, List<({String hash, String name, String mixsongid})> items})
  >
  dislikeEdits =
      <
        ({bool add, List<({String hash, String name, String mixsongid})> items})
      >[];
  List<DislikedTrack> remoteDislikes = <DislikedTrack>[];
  bool failDislikeEdit = false;

  @override
  Future<void> editAccountDislikes(
    String token,
    String userid, {
    required bool add,
    required List<({String hash, String name, String mixsongid})> items,
    int moduleId = KugouAccountApi.dislikeModuleId,
  }) async {
    if (failDislikeEdit) throw const AccountHttpException('官方黑名单写入失败');
    dislikeEdits.add((add: add, items: List.of(items)));
  }

  @override
  Future<List<DislikedTrack>> fetchAccountDislikes(
    String token,
    String userid, {
    int pageSize = 500,
    int moduleId = KugouAccountApi.dislikeModuleId,
  }) async {
    return List<DislikedTrack>.of(remoteDislikes);
  }

  @override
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
    fmCalls++;
    fmRemains.add(remain);
    if ((feedbackHash ?? '').isNotEmpty) {
      fmReports.add((
        action: feedbackGarbage ? 'garbage' : 'play',
        hash: feedbackHash,
        garbage: feedbackGarbage,
        remain: remain,
      ));
    }
    if (deadToken) throw const AccountHttpException('登录信息失效(20017)');
    return <Track>[
      for (var i = 0; i < fmPerCall; i++)
        _track('fm$fmCalls-$i', 'FM 曲目 $fmCalls-$i', '歌手$fmCalls', 200),
    ];
  }

  @override
  Future<List<Track>> fetchStyleCard(
    String token,
    String userid,
    int cardId,
  ) async {
    styleCalls++;
    return <Track>[
      _track('card$cardId-$styleCalls', '官方频道 $cardId', '酷狗', 180),
    ];
  }
}

class _FakeBridge implements AccountNativeBridge {
  int riskCalls = 0;
  int webCalls = 0;
  LoginResult webResult = const LoginResult(token: 'webtok', userid: '9');
  String? lastTxAppId;

  @override
  Future<Map<String, String>?> riskVerify(String txAppId) async {
    riskCalls++;
    lastTxAppId = txAppId;
    return const <String, String>{'ticket': 't', 'randstr': 'r'};
  }

  @override
  Future<LoginResult?> loginWeb() async {
    webCalls++;
    return webResult;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('账号加密约定', () {
    test('MD5 / 签名排序 / signParamsKey 与旧实现一致', () {
      expect(md5Hex('abc'), '900150983cd24fb0d6963f7d28e17f72');
      // 概念版身份：md5(appid 3116 + lite 盐 + clientver 11440 + 时间戳)。
      expect(
        signParamsKey('1700000000000'),
        'd0ea4884a9807886a7c7e582cda713fa',
      );
      expect(
        sortedParams(<String, Object?>{'b': 2, 'a': '纯', 'c': null}),
        'a=纯b=2c=null',
      );
      expect(
        signSorted('salt', <String, Object?>{'b': 2, 'a': '纯', 'c': null}),
        md5Hex('salta=纯b=2c=nullsalt'),
      );
      expect(
        signSorted('salt', <String, Object?>{'b': 2, 'a': 1}, '{"x":1}'),
        md5Hex('salta=1b=2{"x":1}salt'),
      );
    });

    test('AES-CBC PKCS7 与 crypto-js 输出的 hex 一致，并可解密回原文', () {
      final first = aesEncrypt(
        'hello 萌音',
        key: '0123456789abcdef',
        iv: '0123456789abcdef',
      );
      expect(first.cipherHex, '3f603df1d202fc3d241ee8e9a896753b');
      expect(first.sessionKey, '0123456789abcdef');
      expect(
        aesDecrypt(
          '3f603df1d202fc3d241ee8e9a896753b',
          '0123456789abcdef',
          iv: '0123456789abcdef',
        ),
        'hello 萌音',
      );
      expect(
        aesDecrypt(
          'cf2e1df6422799fd4f755de8493d6774',
          '90b8382a1bb4ccdcf063102053fd75b8',
        ),
        '{"a":1}',
      );

      final second = aesEncrypt(
        '{"a":1}',
        key: '90b8382a1bb4ccdcf063102053fd75b8',
        iv: 'f063102053fd75b8',
      );
      expect(second.cipherHex, 'cf2e1df6422799fd4f755de8493d6774');

      final random = aesEncrypt('secret', random: _FixedRandom());
      expect(random.sessionKey, 'abcdefghijklmnop');
      expect(
        aesDecrypt(random.cipherHex, md5Hex('abcdefghijklmnop')),
        'secret',
      );
    });

    test('RSA 裸加密是 256 位小写 hex 且可复现，PKCS1 输出大写 hex', () {
      // 概念版公钥（不是原版酷狗标准版公钥）：固定明文的密文与独立计算结果一致。
      expect(rsaLiteModulusHex.length, 256);
      expect(rsaLiteModulusHex.startsWith('C40A2D0D'), isTrue);
      final raw = rsaRawEncrypt('{"clienttime_ms":1,"key":"k"}');
      expect(raw.length, 256);
      expect(RegExp(r'^[0-9a-f]+$').hasMatch(raw), isTrue);
      expect(rsaRawEncrypt('{"clienttime_ms":1,"key":"k"}'), raw);
      expect(
        raw,
        '02486e1bf94dfa4fa9f608fe74c7012d7e3103c4b1e60de96444ad4ae34ca1fe'
        '3fbd87d22d644361da42f867ed0aafb52496084fa5de9c57c0cc1e2d73fb9119'
        'e57b9de1f37e624c3767b3b1ef65bfc4da8c61a16674c9d25b611813cf680273'
        'f164612681fae9839ec94686feb6185b1fcba155f7438fc36ab222198018300e',
      );
      expect(rsaRawEncrypt('a') == raw, isFalse);

      expect(rsaRawEncrypt('x' * 128), hasLength(256));
      expect(() => rsaRawEncrypt('x' * 129), throwsA(anything));

      final pkcs = rsaEncrypt('hello');
      expect(pkcs.length, 256);
      expect(RegExp(r'^[0-9A-F]+$').hasMatch(pkcs), isTrue);
    });

    test('base64ToHex 转换正确', () {
      expect(base64ToHex('AQID'), '010203');
      expect(base64ToHex('AA=='), '00');
    });
  });

  group('酷狗账号 API 解析', () {
    late MemoryKeyValueStore store;
    late KugouAccountApi api;
    late _FakeHttp http;

    setUp(() {
      store = MemoryKeyValueStore();
      http = _FakeHttp((call) => _json(<String, Object?>{'status': 0}));
      api = KugouAccountApi(
        http: http,
        store: store,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
    });

    test('扫码创建与轮询状态映射（过期/等待/已扫/成功）', () async {
      http.handler = (call) {
        if (call.url.contains('/v2/qrcode')) {
          return _json(<String, Object?>{
            'status': 1,
            'data': <String, Object?>{
              'qrcode': 'qr-key-1',
              'qrcode_img': _png1x1,
            },
          });
        }
        return _json(<String, Object?>{
          'status': 1,
          'data': <String, Object?>{
            'status': 4,
            'token': 'tk',
            'userid': '42',
            'nickname': '阿萌',
            'pic': 'https://p/1.png',
          },
        });
      };

      final ticket = await api.createQr();
      expect(ticket.key, 'qr-key-1');
      expect(ticket.image, _png1x1);
      expect(http.calls.first.url, contains('/v2/qrcode'));
      expect(http.calls.first.url, contains('appid=1014'));
      expect(http.calls.first.url, contains('signature='));

      final ok = await api.pollQr('qr-key-1');
      expect(ok.status, QrStatus.ok);
      expect(ok.token, 'tk');
      expect(ok.userid, '42');
      expect(ok.nickname, '阿萌');
      expect(ok.avatar, 'https://p/1.png');

      for (final entry in <int, QrStatus>{
        0: QrStatus.expired,
        1: QrStatus.waiting,
        2: QrStatus.scanned,
      }.entries) {
        http.handler = (_) => _json(<String, Object?>{
          'status': 1,
          'data': <String, Object?>{'status': entry.key},
        });
        expect((await api.pollQr('k')).status, entry.value);
      }
      http.handler = (_) =>
          _json(<String, Object?>{'status': 1, 'data': 'bad'});
      expect((await api.pollQr('k')).status, QrStatus.waiting);
    });

    test('歌单加歌与新建歌单走网关路径，不带 x-router（线上 404 回归）', () async {
      http.handler = (call) => _json(<String, Object?>{
        'status': 1,
        'error_code': 0,
        'data': <String, Object?>{'listid': 77, 'global_collection_id': 'g77'},
      });

      await api.addSongsToCloudList('tok', '42', '2', <CloudUploadSong>[
        const CloudUploadSong(name: '稻香 - 周杰伦', hash: 'HASH_DX'),
      ]);
      final add = http.calls.last;
      expect(add.url, contains('/cloudlist.service/v6/add_song'));
      expect(
        add.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('x-router')),
      );
      final addBody = jsonDecode(add.body) as Map<String, dynamic>;
      expect(addBody['listid'], 2);
      expect((addBody['data'] as List).single['hash'], 'HASH_DX');

      final created = await api.createCloudPlaylist('tok', '42', '夜跑');
      final addList = http.calls.last;
      expect(addList.url, contains('/cloudlist.service/v5/add_list'));
      expect(
        addList.headers.keys.map((key) => key.toLowerCase()),
        isNot(contains('x-router')),
      );
      expect(created.listid, '77');
      expect(created.gid, 'g77');

      await api.removeSongsFromCloudList('tok', '42', '2', <String>['99']);
      final del = http.calls.last;
      expect(del.url, contains('/v4/delete_songs'));
      expect(del.headers['x-router'], 'cloudlist.service.kugou.com');
    });

    test('创建二维码返回空数据时给出中文错误', () async {
      http.handler = (_) => _json(<String, Object?>{'status': 0});
      await expectLater(
        api.createQr(),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('二维码生成失败'),
          ),
        ),
      );
    });

    test('发送短信验证码：正常成功、触发风控事件、频率限制', () async {
      http.handler = (_) => _json(<String, Object?>{'status': 1});
      await api.sendSmsCode('13800001111');
      expect(http.calls.last.body, contains('"businessid":5'));
      expect(http.calls.last.body, contains('"mobile":"13800001111"'));

      http.handler = (_) => _json(<String, Object?>{
        'status': 0,
        'error_code': 20028,
        'data': <String, Object?>{'ssaCode': 'evt-1'},
      });
      await expectLater(
        api.sendSmsCode('13800001111'),
        throwsA(
          isA<RiskVerificationRequired>().having(
            (e) => e.eventId,
            'eventId',
            'evt-1',
          ),
        ),
      );

      http.handler = (_) =>
          _json(<String, Object?>{'status': 0, 'error': '发送太频繁'});
      await expectLater(
        api.sendSmsCode('13800001111'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            '发送太频繁',
          ),
        ),
      );
    });

    test('发送短信验证码：从响应头 ssa-code 识别风控事件', () async {
      http.handler = (_) => _json(
        <String, Object?>{'status': 0, 'error_code': 20028},
        headers: <String, String>{'ssa-code': 'evt-header'},
      );
      await expectLater(
        api.sendSmsCode('13800001111'),
        throwsA(
          isA<RiskVerificationRequired>().having(
            (e) => e.eventId,
            'eventId',
            'evt-header',
          ),
        ),
      );
    });

    test('短信登录：多账号让用户选，secu_params 解密拿到 token', () async {
      http.handler = (_) => _json(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{
          'info_list': <Map<String, Object?>>[
            <String, Object?>{'userid': '11', 'nickname': '甲', 'p_grade': 1},
            <String, Object?>{
              'userid': '22',
              'nick_name': '乙',
              'pic': 'https://p/2.png',
            },
          ],
        },
      });
      await expectLater(
        api.loginBySms('13800001111', '123456'),
        throwsA(
          isA<AccountSelectionRequired>().having(
            (e) => e.accounts.length,
            'length',
            2,
          ),
        ),
      );

      // 第二次带上 selectedUserId，服务端返回 secu_params（用本次随机会话密钥加密）。
      final fixed = _FixedRandom();
      final secretApi = KugouAccountApi(
        http: http,
        store: store,
        random: fixed,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final sessionKey = md5Hex('abcdefghijklmnop');
      final enc = aesEncrypt(
        jsonEncode(<String, String>{'token': 'tok-secu', 'userid': '22'}),
        key: sessionKey,
        iv: sessionKey.substring(16),
      );
      http.handler = (_) => _json(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{'secu_params': enc.cipherHex, 'vip_type': 2},
      });
      final result = await secretApi.loginBySms(
        '13800001111',
        '123456',
        selectedUserId: '22',
      );
      expect(result.token, 'tok-secu');
      expect(result.userid, '22');
      expect(result.vipType, 2);

      final body = jsonDecode(http.calls.last.body) as Map<String, dynamic>;
      expect(body['userid'], '22');
      expect(body['mobile'], '13*****1');
      expect((body['pk'] as String).length, 256);
      expect((body['key'] as String).length, 32);

      http.handler = (_) =>
          _json(<String, Object?>{'status': 0, 'error': '验证码错误'});
      await expectLater(
        api.loginBySms('13800001111', '000000', selectedUserId: '22'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            '验证码错误',
          ),
        ),
      );
    });

    test('概念版短信登录：带 t1/t2/dev 与 lite 签名字段，pk 用概念版公钥', () async {
      await store.setString(
        'moe.device.v1',
        jsonEncode(
          const DeviceIdentity(
            mid: 'mid-1',
            dfid: 'dfid-old',
            registered: true,
          ).toJson(),
        ),
      );
      final fixedApi = KugouAccountApi(
        http: http,
        store: store,
        random: _FixedRandom(),
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      http.handler = (_) => _json(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{'token': 'tok-lite', 'userid': '42'},
      });
      final result = await fixedApi.loginBySms('13800001111', '123456');
      expect(result.token, 'tok-lite');
      final call = http.calls.last;
      final query = Uri.parse(call.url).queryParameters;
      expect(query['appid'], '3116');
      expect(query['clientver'], '11440');
      final signed = <String, Object?>{...query}..remove('signature');
      expect(
        query['signature'],
        signSorted(KugouAccountApi.liteSalt, signed, call.body),
      );
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      expect(body.containsKey('t3'), isFalse);
      expect(body['dfid'], isNotEmpty);
      expect(body['dev'], isNotEmpty);
      expect(body['gitversion'], isNotEmpty);
      expect(
        body['key'],
        md5Hex('3116${KugouAccountApi.liteSalt}11440${body['clienttime_ms']}'),
      );
      // pk 用概念版公钥加密 {clienttime_ms, key}，并转大写。
      expect(
        body['pk'],
        '01778864A125157E414221798414E0A9D5D01485360EA935894E901D32D3468F'
        'CEC78757AE3655A3E68546DE6E7D52FB0AACBAB88A8244639B59B7479B26222C'
        '6B1D40B34E03C82F83E6507FF8262D079D39A35E3AC35A3A722DA22FDBADEBCC'
        '4301329AE3C3C8E7F34A5BDE059564F5C8DE8FE17E3A4DACD3F9C239DDB88322',
      );
      // t1 用概念版密钥能解出「|时间戳」。
      expect(
        aesDecrypt(
          '${body['t1']}',
          '5e4ef500e9597fe004bd09a46d8add98',
          iv: '04bd09a46d8add98',
        ),
        '|${body['clienttime_ms']}',
      );
      // t2 解出 guid|固定串|mac|dev|时间戳。
      final t2 = aesDecrypt(
        '${body['t2']}',
        'fd14b35e3f81af3817a20ae7adae7020',
        iv: '17a20ae7adae7020',
      ).split('|');
      expect(t2, hasLength(5));
      expect(t2[1], '0f607264fc6318a92b9e13c65db7cd3c');
      expect(t2[3], body['dev']);
      expect(t2[4], '${body['clienttime_ms']}');
    });

    test('概念版令牌续期：p3/t1/t2/dev 全走概念版参数并解出新 token', () async {
      // 预置已注册设备，避免新建设备消耗固定随机源，让会话密钥可预测。
      await store.setString(
        'moe.device.v1',
        jsonEncode(
          const DeviceIdentity(
            mid: 'mid-1',
            dfid: 'dfid-old',
            registered: true,
          ).toJson(),
        ),
      );
      final secretApi = KugouAccountApi(
        http: http,
        store: store,
        random: _FixedRandom(),
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      // 会话密钥池是小写字母+数字，_FixedRandom 前 16 位 = a..p。
      final sessionKey = md5Hex('abcdefghijklmnop');
      final enc = aesEncrypt(
        jsonEncode(<String, String>{'token': 'tok-new', 'userid': '42'}),
        key: sessionKey,
        iv: sessionKey.substring(16),
      );
      http.handler = (_) => _json(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{'secu_params': enc.cipherHex},
      });
      final next = await secretApi.refreshToken('tok-old', '42');
      expect(next.token, 'tok-new');
      final call = http.calls.last;
      final query = Uri.parse(call.url).queryParameters;
      expect(query['appid'], '3116');
      expect(query['clientver'], '11440');
      expect(call.headers['User-Agent'], KugouAccountApi.uaAndroid);
      final body = jsonDecode(call.body) as Map<String, dynamic>;
      expect(body['dev'], isNotEmpty);
      expect(body['t1'], isA<String>());
      expect(body['t2'], isA<String>());
      // p3 用概念版登录密钥解开是 {clienttime, token}。
      final p3 = jsonDecode(
        aesDecrypt(
          '${body['p3']}',
          'c24f74ca2820225badc01946dba4fdf7',
          iv: 'adc01946dba4fdf7',
        ),
      ) as Map<String, dynamic>;
      expect(p3['token'], 'tok-old');
    });

    test('短信登录失败把服务端文案与错误码带出来', () async {
      http.handler = (_) =>
          _json(<String, Object?>{'status': 0, 'error_code': 20020});
      await expectLater(
        api.loginBySms('13800001111', '123456'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            '登录失败：errcode=20020',
          ),
        ),
      );
      http.handler = (_) => _json(<String, Object?>{
        'status': 0,
        'error': '验证码错误',
        'error_code': 20021,
      });
      await expectLater(
        api.loginBySms('13800001111', '123456'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            '验证码错误',
          ),
        ),
      );
    });

    test('会员信息：取最晚到期时间并区分概念版/豪华 VIP，三路失败给出中文错误', () async {
      http.handler = (_) => _json(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{
          'main_vip_list': <Map<String, Object?>>[
            <String, Object?>{
              'vip_type': 1,
              'is_vip': 1,
              'expire_time': 4102444800,
            },
            <String, Object?>{
              'vip_type': 2,
              'is_vip': 1,
              'expire_time': 4102444900,
            },
          ],
          'busi_vip_list': <Map<String, Object?>>[],
        },
      });
      final vip = await api.fetchVipInfo('t', '1');
      expect(vip.isVip, isTrue);
      expect(vip.vipType, 2);
      expect(vip.label, '豪华 VIP');
      expect(vip.expireAt, 4102444900000);

      http.handler = (_) => _json(<String, Object?>{
        'status': 0,
        'error_code': 20017,
        'error': '登录信息失效',
      });
      await expectLater(
        api.fetchVipInfo('t', '1'),
        throwsA(
          isA<AccountHttpException>()
              .having((e) => e.message, 'message', contains('20017'))
              .having((e) => isAuthDeadText(e.message), 'dead', isTrue),
        ),
      );
    });

    test('云歌单：以概念版身份请求并解析列表、兼容字段名', () async {
      http.handler = (_) => _json(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{
          'info': <Map<String, Object?>>[
            <String, Object?>{
              'listid': '9',
              'gid': 'c9',
              'name': '我喜欢',
              'count': 12,
              'list_create_userid': '1',
            },
            <String, Object?>{
              'list_id': '10',
              'global_collection_id': 'c10',
              'listname': '旧歌单',
              'song_count': 3,
              'list_create_userid': '2',
            },
            <String, Object?>{'name': '空对象'},
          ],
        },
      });
      final lists = await api.fetchCloudPlaylists('t', '1');
      expect(lists.length, 2);
      expect(lists.first.name, '我喜欢');
      expect(lists.first.isOwn, isTrue);
      expect(lists.first.isLike, isTrue);
      expect(lists[1].gid, 'c10');
      expect(lists[1].isOwn, isFalse);
      expect(api.cloudListsTrace.join(), contains('概念版 ✓ 3 个'));
      final call = http.calls.last;
      final query = Uri.parse(call.url).queryParameters;
      expect(query['appid'], '3116');
      expect(query['clientver'], '11440');
      final signed = <String, Object?>{...query}..remove('signature');
      expect(
        query['signature'],
        signSorted(KugouAccountApi.liteSalt, signed, call.body),
      );
    });

    test('云歌单：登录失效（35005）直接抛出交给上层续期重登', () async {
      http.handler = (_) => _json(<String, Object?>{
        'status': 0,
        'error_code': 35005,
        'error': 'token invalid',
      });
      await expectLater(
        api.fetchCloudPlaylists('t', '1'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => isAuthDeadText(e.message),
            'dead',
            isTrue,
          ),
        ),
      );
      expect(api.cloudListsTrace.join(), contains('概念版 ✗'));
    });

    test('云歌单：读取失败时错误里带诊断轨迹', () async {
      http.handler = (_) => _json(<String, Object?>{
        'status': 0,
        'error_code': 502,
        'error': '网关错误',
      });
      await expectLater(
        api.fetchCloudPlaylists('t', '1'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('账号歌单没读到'),
          ),
        ),
      );
    });

    test('云歌单歌曲：解析歌名/歌手/封面/时长/cloudFileid', () async {
      http.handler = (_) => _json(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{
          'info': <Map<String, Object?>>[
            <String, Object?>{
              'filename': '周杰伦 - 夜曲',
              'audio_name': '周杰伦 - 夜曲',
              'hash': 'HASH1',
              'album_audio_id': 101,
              'timelen': 226000,
              'trans_param': <String, Object?>{
                'union_cover': 'https://img/cover1.jpg',
              },
              'fileid': 9001,
              'collecttime': 1662051320,
            },
          ],
        },
      });
      final tracks = await api.fetchCloudTracks(
        't',
        '1',
        const CloudPlaylist(listid: '2', gid: 'g2', name: '通勤', count: 1),
      );
      expect(tracks.single.title, '夜曲');
      expect(tracks.single.artist, '周杰伦');
      expect(tracks.single.duration, 226.0);
      expect(tracks.single.cover, 'https://img/cover1.jpg');
      expect(tracks.single.addedAt, 1662051320);
    });

    test('每日推荐与私人 FM、官方频道解析', () async {
      http.handler = (_) => _json(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{
          'info': <Map<String, Object?>>[
            <String, Object?>{
              'filename': '晴天',
              'hash': 'H2',
              'audio_id': 3,
              'duration': 269,
            },
          ],
        },
      });
      final daily = await api.fetchDailyRecommend('t', '1');
      expect(daily.single.title, '晴天');

      final fm = await api.fetchPersonalFm('t', '1', mode: 'small');
      expect(fm.single.title, '晴天');
      final fmCall = http.calls.last;
      expect(fmCall.url, contains('/persnfm.service/v2/personal_recommend'));
      final fmBody = jsonDecode(fmCall.body) as Map<String, dynamic>;
      expect(fmBody['appid'], 3116);
      expect(fmBody['mode'], 'small');
      expect(fmBody['action'], 'login');
      // 带反馈时 action 变 play，并把上一首的 hash/时长/是否听完带上。
      await api.fetchPersonalFm(
        't',
        '1',
        feedbackHash: 'ABCD',
        feedbackSongId: 3,
        feedbackPlaytime: 40,
        feedbackOverplay: false,
        remain: 5,
      );
      final fbBody = jsonDecode(http.calls.last.body) as Map<String, dynamic>;
      expect(fbBody['action'], 'play');
      expect(fbBody['hash'], 'abcd');
      expect(fbBody['songid'], '3');
      expect(fbBody['playtime'], 40);
      expect(fbBody['is_overplay'], isNull);
      expect(fbBody['remain_songcnt'], 5);

      await api.fetchStyleCard('t', '1', 2);
      expect(
        http.calls.last.url,
        contains('/singlecardrec.service/v1/single_card_recommend'),
      );
      expect(http.calls.last.url, contains('card_id=2'));
    });

    test('风控验证：读取 txappid，提交 KGCodeTX 串', () async {
      http.handler = (call) {
        if (call.url.contains('/verifyservice/v3/get_verify_info')) {
          return _json(<String, Object?>{
            'status': 1,
            'data': <String, Object?>{'v_type': 23, 'txappid': '2024appid'},
          });
        }
        return _json(<String, Object?>{'status': 1});
      };
      final info = await api.fetchRiskVerifyInfo('evt-1');
      expect(info.type, 23);
      expect(info.txAppId, '2024appid');
      await api.submitRiskVerification(
        'evt-1',
        23,
        'KGCodeTX|{"ticket":"t","randstr":"r","txappid":"2024appid"}',
      );
      final submitBody =
          jsonDecode(http.calls.last.body) as Map<String, dynamic>;
      expect('${submitBody['verifycode']}', startsWith('KGCodeTX|'));
      expect(http.calls.last.url, contains('/v4/verify_user_info'));
    });

    test('设备注册：成功写入正式 dfid 并标记 registered', () async {
      // 构造一个注册响应，密文用接口内部同样的 sessionKey 算法生成：
      // 响应体是 AES(hex, key=sessionKey) 字节，sessionKey=随机 6 位。
      final fixed = _FixedRandom();
      final rsaHttp = _FakeHttp((call) => _json(<String, Object?>{}));
      final regStore = MemoryKeyValueStore();
      // 预置设备指纹，确保随机数全部留给 6 位会话密钥（abcdef）。
      await regStore.setString(
        'moe.device.v1',
        jsonEncode(
          const DeviceIdentity(mid: 'mid-1', dfid: 'dfid-old').toJson(),
        ),
      );
      final regApi = KugouAccountApi(
        http: rsaHttp,
        store: regStore,
        random: fixed,
      );
      final digest = md5Hex('abcdef');
      final keyHex = digest.substring(0, 16);
      final ivHex = digest.substring(16, 32);
      final plain = jsonEncode(<String, Object?>{
        'status': 1,
        'data': <String, Object?>{'dfid': 'dfid-final'},
      });
      // 响应体是 AES(hex, key=digest[0:16], iv=digest[16:32]) 的字节流。
      final cipherHex = aesEncrypt(plain, key: keyHex, iv: ivHex).cipherHex;
      final bytes = <int>[
        for (var i = 0; i < cipherHex.length; i += 2)
          int.parse(cipherHex.substring(i, i + 2), radix: 16),
      ];
      rsaHttp.handler = (_) => AccountHttpResponse(
        status: 200,
        text: '',
        bytes: bytes,
        headers: const <String, String>{},
      );

      final device = await regApi.registerDevice('tk', '1');
      expect(device.dfid, 'dfid-final');
      expect(device.registered, isTrue);
      expect(rsaHttp.calls.last.url, contains('/risk/v3/r_register_dev'));
      final saved = jsonDecode(
        (await regApi.store.getString('moe.device.v1'))!,
      ) as Map<String, dynamic>;
      expect(saved['dfid'], 'dfid-final');
      // 注册失败不清空旧 dfid。
      rsaHttp.handler = (_) =>
          _json(<String, Object?>{'status': 0}, status: 500);
      await expectLater(
        KugouAccountApi(
          http: rsaHttp,
          store: MemoryKeyValueStore(),
          random: fixed,
        ).registerDevice('tk', '1'),
        throwsA(isA<AccountHttpException>()),
      );
    });
  });

  group('账号仓库', () {
    late MemorySecureSessionStore secureStore;
    late MemoryKeyValueStore store;
    late _FakeApi api;
    late DateTime now;
    late AccountRepository repo;

    setUp(() async {
      secureStore = MemorySecureSessionStore();
      store = MemoryKeyValueStore();
      await store.setString(
        'moe.device.v1',
        jsonEncode(
          const DeviceIdentity(
            mid: 'mid-1',
            dfid: 'dfid-old',
            registered: true,
          ).toJson(),
        ),
      );
      api = _FakeApi(store: store, now: () => now);
      now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      repo = AccountRepository(
        api: api,
        sessionStore: secureStore,
        store: store,
        bridge: _FakeBridge(),
        now: () => now,
      );
    });

    test('acceptLogin 立即落盘并返回，设备注册与续期在后台完成', () async {
      await store.setString(
        'moe.device.v1',
        jsonEncode(
          const DeviceIdentity(
            mid: 'mid-1',
            dfid: 'dfid-old',
            registered: false,
          ).toJson(),
        ),
      );
      final session = await repo.acceptLogin(
        token: 'tok_abc',
        userid: 'u1',
        nickname: '阿萌',
      );
      // 登录弹层不等设备注册：acceptLogin 返回时凭证已落盘。
      expect(session.token, 'tok_abc');
      expect((await secureStore.load()).token, 'tok_abc');
      expect(repo.meta.loginAt, now.millisecondsSinceEpoch);

      // 后台注册换了正式 dfid 后会顺手续一次 token，落盘的是最新凭证。
      for (var i = 0; i < 20 && api.refreshCalls == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(api.registerCalls, 1);
      expect(api.registeredTokens, <String>['tok_abc']);
      expect(api.refreshCalls, 1);
      expect(repo.session.token, 'tok_new_12345678');
      expect((await secureStore.load()).token, 'tok_new_12345678');
    });

    test('acceptLogin 时设备注册失败也保留登录态', () async {
      final failing = _FailingRegisterApi(store: store);
      final repo2 = AccountRepository(
        api: failing,
        sessionStore: secureStore,
        store: store,
        bridge: _FakeBridge(),
        now: () => now,
      );
      final session = await repo2.acceptLogin(token: 'tok', userid: 'u1');
      expect(session.isLoggedIn, isTrue);
      expect((await secureStore.load()).token, 'tok');
    });

    test('刷新单飞：并发只发一次请求，成功后更新会话、回调并清 tokenDead', () async {
      await repo.acceptLogin(token: 'tok_old_12345678', userid: 'u1');
      api.refreshDelay = const Duration(milliseconds: 30);
      var sessionCallbacks = 0;
      repo.onSessionUpdated = (_) => sessionCallbacks++;
      final a = repo.refreshSession('tok_old_12345678', 'u1');
      final b = repo.refreshSession('tok_old_12345678', 'u1');
      final results = await Future.wait(<Future<RefreshedSession>>[a, b]);
      expect(api.refreshCalls, 1);
      expect(results[0].token, 'tok_new_12345678');
      expect(results[1].token, 'tok_new_12345678');
      expect(sessionCallbacks, 1);
      expect(repo.session.token, 'tok_new_12345678');
      expect((await secureStore.load()).token, 'tok_new_12345678');
      expect(repo.meta.refreshCount, 1);
      expect(repo.tokenDead, isFalse);
    });

    test('刷新失败进入 5 分钟冷却，期间不再打接口并给中文提示', () async {
      await repo.acceptLogin(token: 'tok_old', userid: 'u1');
      api.failRefresh = true;
      await expectLater(
        repo.refreshSession('tok_old', 'u1'),
        throwsA(isA<AccountHttpException>()),
      );
      expect(api.refreshCalls, 1);
      await expectLater(
        repo.refreshSession('tok_old', 'u1'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('刚续期失败过'),
          ),
        ),
      );
      expect(api.refreshCalls, 1);

      now = now.add(const Duration(minutes: 6));
      await expectLater(
        repo.refreshSession('tok_old', 'u1'),
        throwsA(isA<AccountHttpException>()),
      );
      expect(api.refreshCalls, 2);
    });

    test('withAuth 遇到登录失效：到期可直接续期重试一次；未到期标记失效', () async {
      await repo.acceptLogin(token: 'tok_old', userid: 'u1');
      now = now.add(const Duration(minutes: 31));
      final value = await repo.withAuth((token, uid) async {
        if (token == 'tok_old') {
          throw const AccountHttpException('登录信息失效 20017');
        }
        return '$uid:$token';
      });
      expect(value, 'u1:tok_new_12345678');
      expect(api.refreshCalls, 1);

      // 刚续过期又失效：不无限续，直接标记 tokenDead。
      await repo.acceptLogin(token: 'tok_old2', userid: 'u1');
      await expectLater(
        repo.withAuth(
          (token, uid) async => throw const AccountHttpException('请重新登录'),
        ),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('登录已失效'),
          ),
        ),
      );
      expect(repo.tokenDead, isTrue);
    });

    test('withAuth 续期失败也标记 tokenDead', () async {
      await repo.acceptLogin(token: 'tok_old', userid: 'u1');
      now = now.add(const Duration(minutes: 31));
      api.failRefresh = true;
      await expectLater(
        repo.withAuth(
          (token, uid) async => throw const AccountHttpException('登录信息失效'),
        ),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('续期也没成'),
          ),
        ),
      );
      expect(repo.tokenDead, isTrue);
    });

    test('未登录调用 withAuth 直接提示', () async {
      await expectLater(
        repo.withAuth((t, u) async => 1),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('还没登录'),
          ),
        ),
      );
    });

    test('prolongIfStale：12 小时内不续，超过 12 小时续一次', () async {
      await repo.acceptLogin(token: 'tok_old', userid: 'u1');
      await repo.prolongIfStale();
      expect(api.refreshCalls, 0);
      now = now.add(const Duration(hours: 13));
      await repo.prolongIfStale();
      expect(api.refreshCalls, 1);
      expect(repo.session.token, 'tok_new_12345678');
    });

    test('升级后旧的标准版登录态（没有概念版身份标记）重启即清掉，要求重新登录', () async {
      // _FakeApi 夹具默认替其它用例写了概念版标记；这里模拟从旧版本升级上来。
      await store.remove(AccountRepository.loginIdentityKey);
      await secureStore.save(
        const AccountSession(token: 'std-token', userid: 'u1', nickname: '阿萌'),
      );
      await store.setString(
        'moe.playauth.v1',
        '{"userid":"u1","auth":"old-std-auth"}',
      );
      await repo.restore();
      expect(repo.session.isLoggedIn, isFalse);
      expect((await secureStore.load()).isLoggedIn, isFalse);
      expect(await store.getString('moe.playauth.v1'), isNull);
    });

    test('带概念版身份标记的登录态重启后保留', () async {
      await store.setString(
        AccountRepository.loginIdentityKey,
        AccountRepository.loginIdentityConcept,
      );
      await secureStore.save(
        const AccountSession(token: 'tok_concept', userid: 'u1'),
      );
      await repo.restore();
      expect(repo.session.token, 'tok_concept');
    });

    test('logout 清空会话与元信息', () async {
      await repo.acceptLogin(token: 'tok', userid: 'u1');
      await repo.logout();
      expect(repo.session.isLoggedIn, isFalse);
      expect((await secureStore.load()).isLoggedIn, isFalse);
      expect(repo.meta.loginAt, 0);
    });
  });

  group('云端歌库控制器', () {
    late MemorySecureSessionStore secureStore;
    late _FakeApi api;
    late ProviderContainer container;

    Future<void> login() async {
      await secureStore.save(
        const AccountSession(token: 'tok', userid: 'u1', nickname: '阿萌'),
      );
    }

    ProviderContainer makeContainer() {
      final c = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(api.store),
          secureSessionStoreProvider.overrideWithValue(secureStore),
          accountNativeBridgeProvider.overrideWithValue(_FakeBridge()),
          kugouAccountApiProvider.overrideWithValue(api),
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          kugouClientProvider.overrideWithValue(FakeKugouClient()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(kugou: FakeKugouClient()),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<void> bootAccount(ProviderContainer c) async {
      c.listen(accountControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    setUp(() {
      secureStore = MemorySecureSessionStore();
      api = _FakeApi();
      container = makeContainer();
    });

    test('未登录时不请求歌单，登录后加载并写入缓存', () async {
      await container
          .read(cloudLibraryControllerProvider.notifier)
          .loadPlaylists();
      expect(api.cloudCalls, 0);
      expect(container.read(cloudLibraryControllerProvider).playlists, isEmpty);

      await login();
      container = makeContainer();
      await bootAccount(container);
      container.listen(cloudLibraryControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final state = container.read(cloudLibraryControllerProvider);
      expect(api.cloudCalls, greaterThanOrEqualTo(1));
      expect(state.playlists.length, 2);
      expect(state.listsFromCache, isFalse);
      expect(
        await api.store.getString('mo.cloud.lists.v1'),
        contains('我喜欢的音乐'),
      );
    });

    test('登录后失败保留旧缓存并暴露错误，可强制刷新恢复', () async {
      await login();
      await api.store.setString(
        'mo.cloud.lists.v1',
        jsonEncode(<String, Object?>{
          'userid': 'u1',
          'at': 1,
          'list': <Map<String, Object?>>[
            <String, Object?>{
              'listid': '1',
              'gid': 'g1',
              'name': '旧缓存歌单',
              'count': 5,
              'isOwn': true,
              'isLike': true,
            },
          ],
        }),
      );
      api.failCloud = true;
      container = makeContainer();
      await bootAccount(container);
      container.listen(cloudLibraryControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 80));
      var state = container.read(cloudLibraryControllerProvider);
      expect(state.playlists.single.name, '旧缓存歌单');
      expect(state.listsFromCache, isTrue);
      expect(state.listsError, contains('账号歌单没读到'));

      api.failCloud = false;
      await container
          .read(cloudLibraryControllerProvider.notifier)
          .loadPlaylists(force: true);
      state = container.read(cloudLibraryControllerProvider);
      expect(state.playlists.length, 2);
      expect(state.listsError, isNull);
      expect(state.listsFromCache, isFalse);
    });

    test('拉歌单歌曲与每日推荐，当天缓存不重复请求', () async {
      await login();
      container = makeContainer();
      await bootAccount(container);
      container.listen(cloudLibraryControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final notifier = container.read(cloudLibraryControllerProvider.notifier);
      await notifier.loadPlaylists(force: true);
      final tracks = await notifier.fetchPlaylistTracks(
        const CloudPlaylist(listid: '1', gid: 'g1', name: '我喜欢的音乐', count: 2),
      );
      expect(tracks.map((t) => t.title), <String>['夜曲', '稻香']);

      await notifier.loadDaily(force: true);
      expect(
        container.read(cloudLibraryControllerProvider).dailyTracks.single.title,
        '晴天',
      );
      final calls = api.dailyCalls;
      await notifier.loadDaily();
      expect(api.dailyCalls, calls);
    });

    test('每日推荐旧缓存可恢复，接口失败时仍展示旧歌单并允许重试', () async {
      await login();
      await api.store.setString(
        'mo.fm.daily.v1',
        jsonEncode(<String, Object?>{
          'date': '2020-01-01',
          'tracks': <Map<String, Object?>>[
            _track('old', '旧日推荐', '歌手', 200).toJson(),
          ],
        }),
      );
      api.failDaily = true;
      container = makeContainer();
      await bootAccount(container);
      container.listen(cloudLibraryControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 80));
      var state = container.read(cloudLibraryControllerProvider);
      expect(state.dailyTracks.single.title, '旧日推荐');
      expect(state.dailyError, contains('每日推荐接口异常'));

      // 切到另一个账号后不沿用旧账号的每日推荐缓存。
      api.failDaily = false;
      final second = MemorySecureSessionStore();
      await second.save(const AccountSession(token: 'tok2', userid: 'u2'));
      final fresh = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(api.store),
          secureSessionStoreProvider.overrideWithValue(second),
          accountNativeBridgeProvider.overrideWithValue(_FakeBridge()),
          kugouAccountApiProvider.overrideWithValue(api),
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          kugouClientProvider.overrideWithValue(FakeKugouClient()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(kugou: FakeKugouClient()),
          ),
        ],
      );
      addTearDown(fresh.dispose);
      await bootAccount(fresh);
      fresh.listen(cloudLibraryControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 80));
      state = fresh.read(cloudLibraryControllerProvider);
      expect(state.dailyTracks.single.title, '晴天');
      // 旧账号的本地缓存没有沿用给新账号歌单列表。
      expect(state.playlists.any((item) => item.name == '旧缓存歌单'), isFalse);
    });
  });

  group('私人 FM 控制器', () {
    ProviderContainer makeFmContainer(
      MemorySecureSessionStore secureStore,
      _FakeApi api,
    ) {
      final c = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(api.store),
          secureSessionStoreProvider.overrideWithValue(secureStore),
          accountNativeBridgeProvider.overrideWithValue(_FakeBridge()),
          kugouAccountApiProvider.overrideWithValue(api),
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          kugouClientProvider.overrideWithValue(FakeKugouClient()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(kugou: FakeKugouClient()),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('选频道与开播分离；开播拉一批去重歌曲并标记 fm 队列；换台不重复', () async {
      final secureStore = MemorySecureSessionStore();
      await secureStore.save(
        const AccountSession(token: 'tok', userid: 'u1', nickname: '阿萌'),
      );
      final api = _FakeApi();
      final container = makeFmContainer(secureStore, api);
      container.listen(accountControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      container.listen(fmControllerProvider, (_, _) {});

      final fm = container.read(fmControllerProvider.notifier);
      await fm.selectMode(FmMode.small);
      expect(api.fmCalls, 0, reason: '只切频道不能自动开播');
      expect(container.read(fmControllerProvider).mode, FmMode.small);
      expect(container.read(fmControllerProvider).active, isFalse);

      await fm.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(api.fmCalls, 1);
      expect(container.read(fmControllerProvider).active, isTrue);
      expect(api.styleCalls, 0);
      expect(await api.store.getString('mo.fm.seen.v1'), isNotNull);
      final player = container.read(playerControllerProvider);
      expect(player.queueOrigin, 'fm');
      expect(player.queue.length, greaterThanOrEqualTo(2));
      expect(player.track?.title, contains('FM 曲目 1'));

      // 切到官方频道：因为正在播，会按新频道重新开播。
      await fm.selectMode(FmMode.classic);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(api.styleCalls, greaterThanOrEqualTo(1));
      expect(container.read(fmControllerProvider).active, isTrue);
      expect(container.read(playerControllerProvider).queueOrigin, 'fm');

      fm.stop();
      expect(container.read(fmControllerProvider).active, isFalse);
    });

    test('只用酷狗官方 FM 推荐，不用歌手搜索补满队列；切歌回传剩余未播数', () async {
      final secureStore = MemorySecureSessionStore();
      await secureStore.save(
        const AccountSession(token: 'tok', userid: 'u1', nickname: '阿萌'),
      );
      final api = _FakeApi();
      final container = makeFmContainer(secureStore, api);
      container.listen(accountControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      container.listen(fmControllerProvider, (_, _) {});
      final playerCtrl = container.read(playerControllerProvider.notifier);
      await playerCtrl.playTrack(_track('seed', 'M.J.', 'MJ', 200));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final fm = container.read(fmControllerProvider.notifier);
      await fm.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      var player = container.read(playerControllerProvider);
      expect(player.queueOrigin, 'fm');
      expect(player.queue, hasLength(2), reason: '只放官方返回的 2 首，不再本地搜索补歌');
      expect(player.queue.every((t) => t.title.startsWith('FM 曲目')), isTrue);

      await playerCtrl.next();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      player = container.read(playerControllerProvider);
      expect(api.fmRemains.length, 2);
      expect(api.fmRemains.last, 0);
      expect(player.queue, hasLength(4));
      expect(
        player.queue.skip(2).every((t) => t.title.startsWith('FM 曲目')),
        isTrue,
      );
    });

    test('快速连切合并上报：防抖窗口内只发最后一次 action=play', () async {
      final secureStore = MemorySecureSessionStore();
      await secureStore.save(
        const AccountSession(token: 'tok', userid: 'u1', nickname: '阿萌'),
      );
      final api = _FakeApi()..fmPerCall = 10;
      final container = makeFmContainer(secureStore, api);
      container.listen(accountControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      container.listen(fmControllerProvider, (_, _) {});
      final playerCtrl = container.read(playerControllerProvider.notifier);
      final fm = container.read(fmControllerProvider.notifier);
      fm.reportDebounce = const Duration(milliseconds: 40);

      await fm.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(api.fmCalls, 1);
      expect(container.read(playerControllerProvider).queue, hasLength(10));

      await playerCtrl.next();
      await playerCtrl.next();
      await playerCtrl.next();
      expect(api.fmCalls, 1, reason: '连续快切时还在防抖窗口里，不应每首都上报');

      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(api.fmCalls, 2, reason: '连续三次快切合并成一次反馈');
      expect(api.fmRemains.last, 6, reason: '带上最后一次切歌后的剩余未播数');
      expect(container.read(playerControllerProvider).queue, hasLength(10));
    });

    test('未登录点开始只提示，不请求接口', () async {
      final secureStore = MemorySecureSessionStore();
      final api = _FakeApi();
      final container = makeFmContainer(secureStore, api);
      container.listen(accountControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      container.listen(fmControllerProvider, (_, _) {});
      await container.read(fmControllerProvider.notifier).start();
      expect(container.read(fmControllerProvider).error, contains('登录'));
      expect(api.fmCalls, 0);
    });

    test('历史去重：已听过的歌不会再次出现在新一批里', () async {
      final secureStore = MemorySecureSessionStore();
      await secureStore.save(const AccountSession(token: 'tok', userid: 'u1'));
      final api = _FakeApi();
      await api.store.setString(
        'mo.fm.seen.v1',
        jsonEncode(<String>['fm1-a', 'fm1-b', 'fm2-a', 'fm2-b']),
      );
      final container = makeFmContainer(secureStore, api);
      container.listen(accountControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      container.listen(fmControllerProvider, (_, _) {});
      final fm = container.read(fmControllerProvider.notifier);
      await fm.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final player = container.read(playerControllerProvider);
      expect(player.track?.id, isNot(anyOf('kugou:fm1-a', 'kugou:fm1-b')));
    });

    test('私人 FM 里不喜欢当前曲：发 action=garbage 回传替代 play 上报，并切下一首', () async {
      final secureStore = MemorySecureSessionStore();
      await secureStore.save(
        const AccountSession(token: 'tok', userid: 'u1', nickname: '阿萌'),
      );
      final api = _FakeApi()..fmPerCall = 3;
      final container = makeFmContainer(secureStore, api);
      container.listen(accountControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      container.listen(fmControllerProvider, (_, _) {});
      final fm = container.read(fmControllerProvider.notifier);
      fm.reportDebounce = const Duration(milliseconds: 30);

      await fm.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      var player = container.read(playerControllerProvider);
      final disliked = player.track!;
      expect(disliked.ref, 'fm1-0');
      expect(player.queue, hasLength(3));

      await fm.onTrackDisliked(disliked);
      player = container.read(playerControllerProvider);
      expect(player.queue.map((t) => t.ref).take(2).toList(), <String>[
        'fm1-1',
        'fm1-2',
      ]);
      expect(player.queue.any((t) => t.ref == 'fm1-0'), isFalse);
      expect(player.track?.ref, 'fm1-1', reason: '正在播的被不喜欢后切到下一首');
      expect(await api.store.getString('mo.fm.seen.v1'), contains('fm1-0'));

      // 防抖窗口过去后：只发了 garbage，没有为这首歌补发 action=play。
      await Future<void>.delayed(const Duration(milliseconds: 90));
      final forDisliked = api.fmReports
          .where((report) => report.hash == 'fm1-0')
          .toList();
      expect(forDisliked, hasLength(1));
      expect(forDisliked.single.action, 'garbage');
      expect(forDisliked.single.garbage, isTrue);
      expect(forDisliked.single.remain, 2, reason: '回传的是切歌前队列里剩余的未播数');
      expect(
        api.fmReports.where((report) => report.action == 'play'),
        isEmpty,
        reason: '切歌时不应把刚标成不喜欢的这首再按 play 上报',
      );
    });

    test('私人 FM 拉新歌时过滤掉已标「不喜欢」的曲目', () async {
      final secureStore = MemorySecureSessionStore();
      await secureStore.save(
        const AccountSession(token: 'tok', userid: 'u1', nickname: '阿萌'),
      );
      final api = _FakeApi()..fmPerCall = 2;
      await api.store.setString(
        kDislikeStoreKey,
        jsonEncode(<String, Object?>{
          'items': <Map<String, Object?>>[
            const DislikedTrack(
              ref: '',
              title: 'FM 曲目 1-0',
              artist: '歌手1',
              at: 1,
            ).toJson(),
          ],
        }),
      );
      final container = makeFmContainer(secureStore, api);
      container.listen(accountControllerProvider, (_, _) {});
      container.listen(dislikeControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      container.listen(fmControllerProvider, (_, _) {});
      final fm = container.read(fmControllerProvider.notifier);

      await fm.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final player = container.read(playerControllerProvider);
      expect(api.fmCalls, 1);
      expect(player.queue.map((t) => t.title).toList(), <String>['FM 曲目 1-1']);
      expect(player.queue.any((t) => t.title == 'FM 曲目 1-0'), isFalse);
    });
  });

  test('isAuthDeadText 识别 20017/20018 与常见失效文案', () {
    expect(isAuthDeadText('errcode=20017'), isTrue);
    expect(isAuthDeadText('token 20018 expired'), isTrue);
    expect(isAuthDeadText('登录信息失效'), isTrue);
    expect(isAuthDeadText('请重新登录'), isTrue);
    expect(isAuthDeadText('token invalid 35005'), isTrue);
    expect(isAuthDeadText('账号歌单没读到'), isFalse);
    expect(isAuthDeadText('网络超时'), isFalse);
  });

  test('AccountHttpException 文本就是中文消息本身', () {
    expect(const AccountHttpException('网络连接失败').toString(), '网络连接失败');
  });

  test('SecureSessionStore 走原生通道失败时回落内存存储', () async {
    final fallback = MemoryKeyValueStore();
    final store = NativeSecureSessionStore(fallbackStore: fallback);
    await store.save(
      const AccountSession(token: 't', userid: '1', nickname: 'n', avatar: 'a'),
    );
    expect(await fallback.getString('moe.account.fallback.v1'), isNotNull);
    final again = NativeSecureSessionStore(
      fallbackStore: MemoryKeyValueStore(),
    );
    expect(await again.load(), AccountSession.empty);
    final reloaded = await NativeSecureSessionStore(fallbackStore: fallback)
        .load();
    expect(reloaded.token, 't');
    await store.clear();
  });

  test('MemorySecureSessionStore 存取清空', () async {
    final store = MemorySecureSessionStore();
    expect((await store.load()).isLoggedIn, isFalse);
    await store.save(const AccountSession(token: 'abc', userid: '3'));
    expect((await store.load()).userid, '3');
    await store.clear();
    expect((await store.load()).isLoggedIn, isFalse);
  });
}

class _FixedRandom implements Random {
  int _i = 0;
  static const _chars = 'abcdefghijklmnopqrstuvwxyz';
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0;
  @override
  int nextInt(int max) {
    final value = _i % max;
    _i++;
    return value;
  }

  String chars(int index) => _chars;
}

class _FailingRegisterApi extends _FakeApi {
  _FailingRegisterApi({super.store});
  @override
  Future<DeviceIdentity> registerDevice(String token, String userid) async {
    throw const AccountHttpException('注册设备失败');
  }
}
