import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/data/device_identity.dart';
import 'package:kesong/features/player/data/kugou_client.dart';
import 'package:kesong/features/player/data/moe_http.dart';
import 'package:kesong/features/player/data/playback_auth.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';

const String _liteSalt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';

String _md5Hex(String text) => md5.convert(utf8.encode(text)).toString();

String _sign(Map<String, String> params, String salt) {
  final keys = params.keys.toList()..sort();
  final body = keys.map((key) => '$key=${params[key]}').join();
  return _md5Hex('$salt$body$salt');
}

class _HttpCall {
  _HttpCall(this.uri, this.headers);

  final Uri uri;
  final Map<String, String> headers;

  String get host => uri.host;
  String get path => uri.path;
  Map<String, String> get q => uri.queryParameters;
}

class _FakeHttp extends MoeHttpClient {
  _FakeHttp(this.handler);

  final Object? Function(_HttpCall call) handler;
  final List<_HttpCall> calls = <_HttpCall>[];

  @override
  Future<Object?> getJson(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
    int retries = 1,
  }) async {
    final call = _HttpCall(uri, headers ?? const <String, String>{});
    calls.add(call);
    return handler(call);
  }
}

class _FakeAuth implements PlaybackAuthSource {
  _FakeAuth(this.store, {this.credentials});

  final KeyValueStore store;
  PlaybackCredentials? credentials;
  int registerCalls = 0;
  int refreshCalls = 0;
  int clearCalls = 0;
  PlaybackCredentials? refreshedTo;

  @override
  PlaybackCredentials? get current => credentials;

  @override
  Future<void> ensureDeviceRegistered(String token, String userid) async {
    registerCalls++;
    final current = await loadOrCreateDeviceIdentity(store);
    final registered = DeviceIdentity(
      dfid: 'REGISTEREDDFID1234567890',
      mid: current.mid,
      registered: true,
    );
    await store.setString(kDeviceStorageKey, jsonEncode(registered.toJson()));
  }

  @override
  Future<PlaybackCredentials?> refresh(String token, String userid) async {
    refreshCalls++;
    final next = refreshedTo;
    if (next != null) credentials = next;
    return next;
  }

  @override
  Future<void> clearAuthCache() async {
    clearCalls++;
    await store.remove(kKugouPlayAuthCacheKey);
  }
}

Track _vipTrack({bool vip = true, KugouAuthTicket? ticket}) {
  return Track(
    id: 'kugou:hash123',
    source: MusicSource.kugou,
    title: '会员歌',
    artist: '歌手',
    ref: 'HASH123',
    vip: vip,
    cloudAudioId: 987654,
    kugouAuthTicket: ticket,
  );
}

void main() {
  late MemoryKeyValueStore store;
  late _FakeAuth auth;
  const creds = PlaybackCredentials(token: 'TOKEN_ABC', userid: '4242');

  setUp(() {
    store = MemoryKeyValueStore();
    auth = _FakeAuth(store, credentials: creds);
  });

  test(
    '登录账号播放会员曲：设备注册 → user_verify → authorization → tracker/v5/url',
    () async {
      final http = _FakeHttp((call) {
        if (call.host == 'gateway.kugou.com' &&
            call.path == '/v1/user_verify') {
          expect(call.q['appid'], '3116');
          expect(call.q['token'], creds.token);
          expect(call.q['userid'], creds.userid);
          expect(call.q['dfid'], 'REGISTEREDDFID1234567890');
          expect(
            call.q['signature'],
            _sign({...call.q}..remove('signature'), _liteSalt),
          );
          expect(call.headers['Cookie'], contains('token=TOKEN_ABC'));
          expect(
            call.headers['Cookie'],
            contains('dfid=REGISTEREDDFID1234567890'),
          );
          return <String, dynamic>{
            'status': 1,
            'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
          };
        }
        if (call.path == '/v1/authorization') {
          expect(call.q['authorization'], 'LOGIN_AUTH');
          expect(call.q['hash'], 'hash123');
          expect(call.q['album_audio_id'], '987654');
          expect(call.q['module_id'], '51');
          expect(
            call.q['signature'],
            _sign({...call.q}..remove('signature'), _liteSalt),
          );
          return <String, dynamic>{
            'status': 1,
            'data': <String, dynamic>{
              'auth': 'SONG_AUTH',
              'open_time': 1730000000,
            },
          };
        }
        if (call.path == '/tracker/v5/url') {
          expect(call.q['auth'], 'SONG_AUTH');
          expect(call.q['open_time'], '1730000000');
          expect(call.q['module_id'], '51');
          expect(call.q['token'], creds.token);
          expect(call.q['userid'], creds.userid);
          expect(call.q['appid'], '3116');
          expect(call.q['clientver'], '11561');
          final mid = call.q['mid']!;
          expect(
            call.q['key'],
            _md5Hex('hash123185672dd44712f60bb1736df5a377e823116${mid}4242'),
          );
          expect(mid, isNotEmpty);
          expect(call.headers['dfid'], 'REGISTEREDDFID1234567890');
          expect(call.headers['mid'], mid);
          expect(call.headers['kg-rc'], '1');
          expect(
            call.q['signature'],
            _sign({...call.q}..remove('signature'), _liteSalt),
          );
          return <String, dynamic>{
            'status': 1,
            'url': <String>['https://cdn.test/vip.flac'],
            'extName': 'flac',
            'bitRate': 999000,
          };
        }
        fail('未预期的请求 ${call.uri}');
      });
      final client = KugouClient(http: http, store: store, authSource: auth);

      final result = await client.resolve(_vipTrack());

      expect(result.url, 'https://cdn.test/vip.flac');
      expect(result.format, 'flac');
      expect(result.bitrate, 999000);
      expect(auth.registerCalls, 1);
      expect(auth.refreshCalls, 0);
      expect(client.resolveTrace, contains('设备注册: dfid 已登记'));
      expect(client.resolveTrace, contains('授权取流: 成功'));
      expect(store.values[kKugouPlayAuthCacheKey], contains('LOGIN_AUTH'));
    },
  );

  test('第二次取流复用缓存的用户级 auth，不再请求 user_verify', () async {
    var verifyCalls = 0;
    final http = _FakeHttp((call) {
      if (call.path == '/v1/user_verify') {
        verifyCalls++;
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 123},
        };
      }
      if (call.path == '/tracker/v5/url') {
        return <String, dynamic>{
          'url': <String>['https://cdn.test/one.mp3'],
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    await store.setString(
      kKugouPlayAuthCacheKey,
      jsonEncode(<String, String>{'userid': '4242', 'auth': 'CACHED_AUTH'}),
    );
    final client = KugouClient(http: http, store: store, authSource: auth);

    await client.resolve(_vipTrack());
    await client.resolve(_vipTrack());

    expect(verifyCalls, 0);
    final authCalls = http.calls.where((c) => c.path == '/v1/authorization');
    expect(authCalls.length, 2);
    expect(
      authCalls.every((c) => c.q['authorization'] == 'CACHED_AUTH'),
      isTrue,
    );
  });

  test('缓存票据被拒时清缓存换新并重试授权', () async {
    await store.setString(
      kKugouPlayAuthCacheKey,
      jsonEncode(<String, String>{'userid': '4242', 'auth': 'STALE_AUTH'}),
    );
    var verifyCalls = 0;
    final http = _FakeHttp((call) {
      if (call.path == '/v1/authorization') {
        if (call.q['authorization'] == 'STALE_AUTH') {
          return <String, dynamic>{'status': 0, 'error': '授权已失效'};
        }
        expect(call.q['authorization'], 'FRESH_AUTH');
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 321},
        };
      }
      if (call.path == '/v1/user_verify') {
        verifyCalls++;
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'FRESH_AUTH'},
        };
      }
      if (call.path == '/tracker/v5/url') {
        return <String, dynamic>{
          'url': <String>['https://cdn.test/fresh.mp3'],
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolve(_vipTrack());

    expect(result.url, 'https://cdn.test/fresh.mp3');
    expect(verifyCalls, 1);
    expect(store.values[kKugouPlayAuthCacheKey], contains('FRESH_AUTH'));
    expect(client.resolveTrace.join(), contains('缓存票据已换新'));
  });

  test('免费曲登录优先走带 token 的 trackercdn v2，不先做授权', () async {
    final http = _FakeHttp((call) {
      expect(call.host, 'trackercdn.kugou.com');
      expect(call.q['token'], creds.token);
      expect(call.q['userid'], creds.userid);
      expect(call.q['vip'], '1');
      return <String, dynamic>{
        'url': <String>['https://cdn.test/free.mp3'],
        'extName': 'mp3',
      };
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolve(_vipTrack(vip: false));

    expect(result.url, 'https://cdn.test/free.mp3');
    expect(http.calls.length, 1);
    expect(auth.registerCalls, 0);
    expect(client.resolveTrace, contains('trackercdn v2+token: 成功'));
  });

  test('会员曲授权失败后退到带 token 的 trackercdn v2', () async {
    final http = _FakeHttp((call) {
      if (call.path == '/v1/user_verify') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{'status': 0, 'error': '无权播放'};
      }
      if (call.path == '/v1/user_verify' || call.path == '/v1/authorization') {
        fail('多重授权不该走到这里');
      }
      if (call.host == 'gateway.kugou.com' &&
          call.path == '/v1/authorization') {
        fail('unreachable');
      }
      if (call.path == '/tracker/v5/url' || call.path.contains('v5/url')) {
        fail('授权失败后不该请求 tracker/v5/url');
      }
      if (call.host == 'trackercdn.kugou.com') {
        expect(call.q['token'], creds.token);
        expect(call.q['vip'], '1');
        return <String, dynamic>{
          'url': <String>['https://cdn.test/token.mp3'],
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolve(_vipTrack());

    expect(result.url, 'https://cdn.test/token.mp3');
    expect(client.resolveTrace.join(), contains('歌曲授权:'));
    expect(client.resolveTrace, contains('trackercdn v2+token: 成功'));
  });

  test('授权取流与 trackercdn 都失败时退到官方 v5/url', () async {
    final http = _FakeHttp((call) {
      if (call.host == 'gateway.kugou.com' && call.path == '/v1/user_verify') {
        return <String, dynamic>{'status': 0, 'error': '未授权设备'};
      }
      if (call.host == 'gateway.kugou.com' &&
          call.path == '/v1/authorization') {
        fail('没有用户级 auth 不该请求授权');
      }
      if (call.host == 'trackercdn.kugou.com') {
        return <String, dynamic>{'status': 2, 'error': '需要付费'};
      }
      if (call.host == 'gateway.kugou.com' && call.path == '/v5/url') {
        expect(call.q['appid'], '3116');
        expect(call.q['clientver'], '11430');
        expect(call.q['token'], creds.token);
        expect(call.q['userid'], creds.userid);
        expect(call.q['hash'], 'hash123');
        expect(call.q['pid'], '411');
        final mid = call.q['mid']!;
        expect(
          call.q['key'],
          _md5Hex('hash123185672dd44712f60bb1736df5a377e823116${mid}4242'),
        );
        expect(
          call.q['signature'],
          _sign({...call.q}..remove('signature'), _liteSalt),
        );
        expect(call.headers['x-router'], 'trackercdn.kugou.com');
        return <String, dynamic>{
          'url': <String>['https://cdn.test/v5.mp3'],
          'extName': 'mp3',
          'bitRate': 128000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolve(_vipTrack());

    expect(result.url, 'https://cdn.test/v5.mp3');
    expect(result.bitrate, 128000);
    expect(client.resolveTrace, contains('v5/url+token: 成功'));
  });

  test('账号授权只走酷狗概念版：首个档位被拒时换概念版另一档，不碰标准版 1005', () async {
    final verifyCalls = <Map<String, String>>[];
    final http = _FakeHttp((call) {
      if (call.path == '/v1/user_verify') {
        verifyCalls.add(call.q);
        if (call.q['clientver'] == '11621') {
          return <String, dynamic>{'status': 0, 'error': '签名不正确'};
        }
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
        };
      }
      if (call.path == '/tracker/v5/url') {
        return <String, dynamic>{
          'status': 1,
          'url': <String>['https://cdn.test/concept.flac'],
          'extName': 'flac',
          'bitRate': 900000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);
    final result = await client.resolveWithQuality(
      _vipTrack(),
      AudioQualityPreference.lossless,
    );
    expect(result.format, 'flac');
    expect(verifyCalls.map((q) => q['clientver']).toList(), <String>[
      '11621',
      '11440',
    ]);
    expect(verifyCalls.every((q) => q['appid'] == '3116'), isTrue);
    expect(verifyCalls.every((q) => q['signature'] != null), isTrue);
  });

  test('未登录时会员曲报错提示登录，而不是旧版 M2 文案', () async {
    final http = _FakeHttp((call) {
      if (call.host == 'trackercdn.kugou.com') {
        expect(call.q.containsKey('token'), isFalse);
        return <String, dynamic>{'status': 2, 'error': '需要付费'};
      }
      if (call.host == 'm.kugou.com') {
        return <String, dynamic>{'error': '需要付费', 'errcode': 20010};
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store);

    await expectLater(
      client.resolve(_vipTrack()),
      throwsA(
        isA<SourceException>().having(
          (error) => error.toString(),
          'message',
          allOf(contains('登录酷狗账号后可以播放'), isNot(contains('M2 接入账号'))),
        ),
      ),
    );
    expect(client.resolveTrace.join(), contains('trackercdn v2: 需要付费'));
    expect(client.resolveTrace.join(), contains('getSongInfo: 需要付费'));
  });

  test('登录失效时续期一次并用新 token 重试成功', () async {
    auth.refreshedTo = const PlaybackCredentials(
      token: 'TOKEN_NEW',
      userid: '4242',
    );
    final http = _FakeHttp((call) {
      final token = call.q['token'] ?? '';
      if (token == 'TOKEN_ABC') {
        if (call.path == '/v1/user_verify') {
          return <String, dynamic>{'status': 20018, 'error': '登录信息失效'};
        }
        if (call.host == 'trackercdn.kugou.com') {
          return <String, dynamic>{'status': 2, 'error': '需要付费'};
        }
        if (call.path == '/v5/url' || call.path == '/tracker/v5/url') {
          return <String, dynamic>{'errcode': 20018, 'errmsg': '登录信息失效'};
        }
        if (call.host == 'm.kugou.com') {
          return <String, dynamic>{'error': '需要付费'};
        }
      }
      if (token == 'TOKEN_NEW') {
        if (call.path == '/v1/user_verify') {
          return <String, dynamic>{
            'status': 1,
            'data': <String, dynamic>{'auth': 'NEW_LOGIN'},
          };
        }
        if (call.path == '/v1/authorization') {
          return <String, dynamic>{
            'status': 1,
            'data': <String, dynamic>{'auth': 'NEW_SONG', 'open_time': 999},
          };
        }
        if (call.path == '/tracker/v5/url') {
          return <String, dynamic>{
            'url': <String>['https://cdn.test/renewed.mp3'],
          };
        }
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolve(_vipTrack());

    expect(result.url, 'https://cdn.test/renewed.mp3');
    expect(auth.refreshCalls, 1);
    expect(auth.clearCalls, 1);
    expect(client.resolveTrace, contains('登录已续期，重试取流'));
  });

  test('私人 FM 票据按 module_id=52 走 FM 身份取流，且不重新申请授权', () async {
    final fmTrack = _vipTrack(
      ticket: const KugouAuthTicket(
        auth: 'FM_AUTH',
        openTime: 777777,
        moduleId: 52,
      ),
    );
    final http = _FakeHttp((call) {
      expect(call.path, '/tracker/v5/url');
      expect(call.q['module_id'], '52');
      expect(call.q['appid'], '3116');
      expect(call.q['clientver'], '11621');
      expect(call.q['version'], '11621');
      expect(call.q['auth'], 'FM_AUTH');
      expect(call.q['open_time'], '777777');
      expect(
        call.q['need_ogg'],
        isNull,
        reason: 'iOS AVPlayer 不支持 OGG，不请求 OGG 流',
      );
      final mid = call.q['mid']!;
      final expectedKey = _md5Hex(
        'hash123185672dd44712f60bb1736df5a377e823116${mid}4242',
      );
      expect(call.q['key'], expectedKey);
      expect(mid, isNotEmpty);
      return <String, dynamic>{
        'url': <String>['https://cdn.test/fm.mp3'],
      };
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolve(fmTrack);

    expect(result.url, 'https://cdn.test/fm.mp3');
    expect(http.calls.where((c) => c.path == '/v1/user_verify'), isEmpty);
    expect(client.resolveTrace, contains('授权取流（FM票据）: 成功'));
  });

  test('高品无损：FM 曲目先按高品哈希回查正式曲库 ID，再申请无损授权', () async {
    final authIds = <String>[];
    final qualities = <String>[];
    final http = _FakeHttp((call) {
      if (call.host == 'complexsearch.kugou.com') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{
            'total': 1,
            'lists': <Object?>[
              <String, dynamic>{
                'FileHash': 'HASH123',
                'SongName': '会员歌',
                'SingerName': '歌手',
                'MixSongID': '493750243',
                'Audioid': 900900900,
                'HQFileHash': 'HQHASH',
                'SQFileHash': 'SQHASH',
                'Duration': 200,
                'PayType': 3,
              },
            ],
          },
        };
      }
      if (call.path == '/v1/user_verify') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        authIds.add(call.q['album_audio_id'] ?? '');
        expect(call.q['hash'], 'sqhash');
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
        };
      }
      if (call.path == '/tracker/v5/url') {
        qualities.add(call.q['quality'] ?? '');
        expect(call.q['hash'], 'sqhash');
        expect(call.q['auth'], 'SONG_AUTH');
        return <String, dynamic>{
          'status': 1,
          'url': <String>['https://cdn.test/fm-lossless.flac'],
          'extName': 'flac',
          'bitRate': 900000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final fmTrack = _vipTrack(
      ticket: const KugouAuthTicket(
        auth: 'FM_AUTH',
        openTime: 777777,
        moduleId: 52,
      ),
    ).copyWith(kugouHqHash: 'HQHASH', kugouSqHash: 'SQHASH');
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolveWithQuality(
      fmTrack,
      AudioQualityPreference.lossless,
    );

    expect(result.format, 'flac');
    expect(result.bitrate, 900000);
    expect(authIds, <String>['493750243']);
    expect(qualities, <String>['flac']);
    expect(client.resolveTrace, contains('FM 曲库匹配: 已对齐正式曲库 ID'));

    // 换一个客户端实例（模拟重启）仍复用本地映射，不再重复搜索曲库。
    final authIds2 = <String>[];
    final http2 = _FakeHttp((call) {
      if (call.host == 'complexsearch.kugou.com') {
        fail('已持久化的 FM 曲库映射不应再次搜索');
      }
      if (call.path == '/v1/authorization') {
        authIds2.add(call.q['album_audio_id'] ?? '');
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
        };
      }
      if (call.path == '/tracker/v5/url') {
        return <String, dynamic>{
          'status': 1,
          'url': <String>['https://cdn.test/fm-lossless-2.flac'],
          'extName': 'flac',
          'bitRate': 900000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final second = KugouClient(http: http2, store: store, authSource: auth);
    final again = await second.resolveWithQuality(
      fmTrack,
      AudioQualityPreference.lossless,
    );
    expect(again.format, 'flac');
    expect(authIds2, <String>['493750243']);
    expect(second.resolveTrace, contains('FM 曲库匹配: 复用本地缓存'));
  });

  test('授权接口返回 OGG 时拒绝并回退到可播放的 mp3', () async {
    final fmTrack = _vipTrack(
      ticket: const KugouAuthTicket(
        auth: 'FM_AUTH',
        openTime: 777777,
        moduleId: 52,
      ),
    );
    final http = _FakeHttp((call) {
      if (call.path == '/tracker/v5/url') {
        return <String, dynamic>{
          'url': <String>['https://cdn.test/fm.ogg'],
          'extName': 'ogg',
          'bitRate': 94000,
        };
      }
      if (call.host == 'trackercdn.kugou.com') {
        return <String, dynamic>{
          'url': <String>['https://cdn.test/fm.mp3'],
          'extName': 'mp3',
          'bitRate': 128000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolve(fmTrack);

    expect(result.url, 'https://cdn.test/fm.mp3');
    expect(result.format, 'mp3');
    expect(client.resolveTrace.join(), contains('不兼容的 OGG'));
  });

  test('FM 播放票据随队列 JSON 持久化并恢复', () {
    final original = _vipTrack(
      ticket: const KugouAuthTicket(
        auth: 'FM_AUTH',
        openTime: 777777,
        moduleId: 52,
      ),
    );
    final restored = Track.fromJson(original.toJson())!;
    expect(restored.kugouAuthTicket, isNotNull);
    expect(restored.kugouAuthTicket!.auth, 'FM_AUTH');
    expect(restored.kugouAuthTicket!.openTime, 777777);
    expect(restored.kugouAuthTicket!.moduleId, 52);
    expect(Track.fromJson(_vipTrack().toJson())!.kugouAuthTicket, isNull);
  });

  test('酷狗音质档位：无损 flac→320→128，高品 320→128，标准仅 128', () {
    expect(kugouQualityLadder(AudioQualityPreference.lossless), <String>[
      'flac',
      '320',
      '128',
    ]);
    expect(kugouQualityLadder(AudioQualityPreference.high), <String>[
      '320',
      '128',
    ]);
    expect(kugouQualityLadder(AudioQualityPreference.standard), <String>[
      '128',
    ]);
  });

  test('无损优先：会员曲授权取流首个请求就是 flac，返回真实无损码率', () async {
    final qualities = <String>[];
    final http = _FakeHttp((call) {
      if (call.path == '/v1/user_verify') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{
            'auth': 'SONG_AUTH',
            'open_time': 1730000000,
          },
        };
      }
      if (call.path == '/tracker/v5/url') {
        qualities.add(call.q['quality'] ?? '');
        return <String, dynamic>{
          'status': 1,
          'url': <String>['https://cdn.test/vip-lossless.flac'],
          'extName': 'flac',
          'bitRate': 999000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolveWithQuality(
      _vipTrack(),
      AudioQualityPreference.lossless,
    );

    expect(qualities, <String>['flac']);
    expect(result.url, 'https://cdn.test/vip-lossless.flac');
    expect(result.format, 'flac');
    expect(result.bitrate, 999000);
    expect(client.resolveTrace, contains('授权取流: 成功'));
  });

  test('无损优先：flac 被拒时自动降到 320，并在收到 320 后停止继续降档', () async {
    final qualities = <String>[];
    final http = _FakeHttp((call) {
      if (call.path == '/v1/user_verify') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
        };
      }
      if (call.path == '/tracker/v5/url') {
        final quality = call.q['quality'] ?? '';
        qualities.add(quality);
        if (quality == 'flac') {
          return <String, dynamic>{'status': 0, 'error': '该音质暂不可用'};
        }
        return <String, dynamic>{
          'status': 1,
          'url': <String>['https://cdn.test/vip-320.mp3'],
          'extName': 'mp3',
          'bitRate': 320000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolveWithQuality(
      _vipTrack(),
      AudioQualityPreference.lossless,
    );

    // 只按概念版身份取流：flac 被拒后降 320，拿到 320 后不再继续请求 128。
    expect(qualities, <String>['flac', '320']);
    expect(result.format, 'mp3');
    expect(result.bitrate, 320000);
  });

  test('高品优先：直接从 320 开始请求，不浪费一次 flac 请求', () async {
    final qualities = <String>[];
    final http = _FakeHttp((call) {
      if (call.path == '/v1/user_verify') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
        };
      }
      if (call.path == '/tracker/v5/url') {
        qualities.add(call.q['quality'] ?? '');
        return <String, dynamic>{
          'status': 1,
          'url': <String>['https://cdn.test/vip-320.mp3'],
          'extName': 'mp3',
          'bitRate': 320000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolveWithQuality(
      _vipTrack(),
      AudioQualityPreference.high,
    );

    expect(qualities, <String>['320']);
    expect(result.bitrate, 320000);
  });

  test('免费曲无损优先：登录态下也走授权取流拿 flac，而不是只拿公开 128k', () async {
    final paths = <String>[];
    final http = _FakeHttp((call) {
      paths.add(call.path);
      if (call.path == '/v1/user_verify') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
        };
      }
      if (call.path == '/tracker/v5/url') {
        return <String, dynamic>{
          'status': 1,
          'url': <String>['https://cdn.test/free-lossless.flac'],
          'extName': 'flac',
          'bitRate': 900000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolveWithQuality(
      _vipTrack(vip: false),
      AudioQualityPreference.lossless,
    );

    expect(result.format, 'flac');
    expect(paths, contains('/v1/authorization'));
    expect(paths.where((p) => p.startsWith('/i/v2')), isEmpty);
  });

  test('无损优先：授权票据接口都没给地址时，v5/url 仍按 flac 请求并成功', () async {
    final v5Qualities = <String>[];
    final http = _FakeHttp((call) {
      if (call.path == '/v1/user_verify') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
        };
      }
      if (call.path == '/tracker/v5/url') {
        return <String, dynamic>{'status': 0, 'error': '无地址'};
      }
      if (call.path == '/v5/url') {
        v5Qualities.add(call.q['quality'] ?? '');
        return <String, dynamic>{
          'url': <String>['https://cdn.test/v5-lossless.flac'],
          'extName': 'flac',
          'bitRate': 980000,
        };
      }
      fail('未预期的请求 ${call.uri}');
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolveWithQuality(
      _vipTrack(),
      AudioQualityPreference.lossless,
    );

    expect(v5Qualities, <String>['flac']);
    expect(result.url, 'https://cdn.test/v5-lossless.flac');
    expect(result.format, 'flac');
    expect(client.resolveTrace, contains('v5/url+token: 成功'));
  });

  group('多音质哈希取流', () {
    const fileHash = 'file128hash0000000000000000000001';
    const hqHash = 'hq320hash00000000000000000000002';
    const sqHash = 'sqflachash0000000000000000000003';

    Track multiQualityTrack() => const Track(
      id: 'kugou:file128',
      source: MusicSource.kugou,
      title: '多档歌',
      artist: '歌手',
      ref: fileHash,
      vip: true,
      cloudAudioId: 555666,
      kugouHqHash: hqHash,
      kugouSqHash: sqHash,
    );

    _FakeHttp makeHttp({
      required List<String> authHashes,
      required List<Map<String, String>> trackerCalls,
      int flacBitrate = 969000,
      String flacExt = 'flac',
    }) {
      return _FakeHttp((call) {
        if (call.path == '/v1/user_verify') {
          return <String, dynamic>{
            'status': 1,
            'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
          };
        }
        if (call.path == '/v1/authorization') {
          authHashes.add(call.q['hash'] ?? '');
          return <String, dynamic>{
            'status': 1,
            'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
          };
        }
        if (call.path == '/tracker/v5/url') {
          trackerCalls.add(Map<String, String>.from(call.q));
          final quality = call.q['quality'];
          if (quality == 'flac') {
            return <String, dynamic>{
              'status': 1,
              'url': <String>['https://cdn.test/lossless.$flacExt'],
              'extName': flacExt,
              'bitRate': flacBitrate,
            };
          }
          if (quality == '320') {
            return <String, dynamic>{
              'status': 1,
              'url': <String>['https://cdn.test/hq.mp3'],
              'extName': 'mp3',
              'bitRate': 320000,
            };
          }
          return <String, dynamic>{
            'status': 1,
            'url': <String>['https://cdn.test/std.mp3'],
            'extName': 'mp3',
            'bitRate': 128000,
          };
        }
        fail('未预期的请求 ${call.uri}');
      });
    }

    test('无损优先：向酷狗传 SQ 哈希申请票据并请求 flac', () async {
      final authHashes = <String>[];
      final trackerCalls = <Map<String, String>>[];
      final http = makeHttp(authHashes: authHashes, trackerCalls: trackerCalls);
      final client = KugouClient(http: http, store: store, authSource: auth);

      final result = await client.resolveWithQuality(
        multiQualityTrack(),
        AudioQualityPreference.lossless,
      );

      expect(authHashes, <String>[sqHash]);
      expect(trackerCalls.first['hash'], sqHash);
      expect(trackerCalls.first['quality'], 'flac');
      expect(trackerCalls.first['album_audio_id'], '555666');
      expect(result.format, 'flac');
      expect(result.bitrate, 969000);
    });

    test('高品优先：向酷狗传 HQ 哈希请求 320，而不是拿 128 哈希硬要', () async {
      final authHashes = <String>[];
      final trackerCalls = <Map<String, String>>[];
      final http = makeHttp(authHashes: authHashes, trackerCalls: trackerCalls);
      final client = KugouClient(http: http, store: store, authSource: auth);

      final result = await client.resolveWithQuality(
        multiQualityTrack(),
        AudioQualityPreference.high,
      );

      expect(authHashes, <String>[hqHash]);
      expect(trackerCalls.first['hash'], hqHash);
      expect(trackerCalls.first['quality'], '320');
      expect(result.bitrate, 320000);
    });

    test('无损降级：SQ 只给 128 时改用 HQ 哈希拿 320 作为最佳可用', () async {
      final authHashes = <String>[];
      final trackerCalls = <Map<String, String>>[];
      final http = makeHttp(
        authHashes: authHashes,
        trackerCalls: trackerCalls,
        flacBitrate: 128000,
        flacExt: 'mp3',
      );
      final client = KugouClient(http: http, store: store, authSource: auth);

      final result = await client.resolveWithQuality(
        multiQualityTrack(),
        AudioQualityPreference.lossless,
      );

      expect(authHashes, <String>[sqHash, hqHash]);
      expect(
        trackerCalls.where((q) => q['quality'] == 'flac').map((q) => q['hash']),
        everyElement(sqHash),
      );
      expect(
        trackerCalls.where((q) => q['quality'] == '320').map((q) => q['hash']),
        everyElement(hqHash),
      );
      expect(trackerCalls.any((q) => q['hash'] == fileHash), isFalse);
      expect(result.bitrate, 320000);
    });

    test('多档哈希随本地库 JSON 持久化不丢失', () {
      final restored = Track.fromJson(multiQualityTrack().toJson())!;
      expect(restored.kugouHqHash, hqHash);
      expect(restored.kugouSqHash, sqHash);
      expect(restored.ref, fileHash);
    });
  });

  test('搜索结果曲目 ID 取 MixSongID（album_audio_id），不是 Audioid（Scid）', () async {
    final http = _FakeHttp((call) {
      expect(call.host, 'complexsearch.kugou.com');
      return <String, dynamic>{
        'status': 1,
        'data': <String, dynamic>{
          'total': 1,
          'lists': <Object?>[
            <String, dynamic>{
              'FileHash': '50522C1253BB8B5EA691C90908252281',
              'SongName': '如果月亮会写诗',
              'SingerName': '余又',
              'MixSongID': '567098940',
              'ID': '567098940',
              'Audioid': 291546170,
              'Scid': 291546170,
              'HQFileHash': 'CD5AB648FCB46CDCD96BEE7AE45E31A4',
              'SQFileHash': 'E68E34CFBAFBA21EE13EF2AB7A5C4D85',
              'Duration': 199,
              'PayType': 3,
            },
          ],
        },
      };
    });
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.search('如果月亮会写诗 余又', pageSize: 10);

    expect(result.tracks, hasLength(1));
    // 291546170 其实是另一首歌（别国语言的专辑）的 album_audio_id，
    // 拿它去授权/取流会放成那首歌；真正的 album_audio_id 在 MixSongID 里。
    expect(result.tracks.first.cloudAudioId, 567098940);
  });

  test('FM 曲库对齐后的版本取不到流时，回退原始 FM 曲目（原始 ID + FM 票据）取流', () async {
    final trackerIds = <String>[];
    final http = _FakeHttp((call) {
      if (call.host == 'complexsearch.kugou.com') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{
            'total': 1,
            'lists': <Object?>[
              <String, dynamic>{
                'FileHash': 'HASH123',
                'SongName': '会员歌',
                'SingerName': '歌手',
                'MixSongID': '493750243',
                'Audioid': 900900900,
                'HQFileHash': 'HQHASH',
                'Duration': 200,
                'PayType': 3,
              },
            ],
          },
        };
      }
      if (call.path == '/v1/user_verify') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'LOGIN_AUTH'},
        };
      }
      if (call.path == '/v1/authorization') {
        return <String, dynamic>{
          'status': 1,
          'data': <String, dynamic>{'auth': 'SONG_AUTH', 'open_time': 5},
        };
      }
      if (call.path == '/tracker/v5/url') {
        final id = call.q['album_audio_id'] ?? '';
        trackerIds.add(id);
        if (id == '493750243') {
          // 对齐出来的版本服务端不认（status=2）。
          return <String, dynamic>{'status': 2};
        }
        return <String, dynamic>{
          'status': 1,
          'url': <String>['https://cdn.test/fm-fallback-320.mp3'],
          'extName': 'mp3',
          'bitRate': 320000,
        };
      }
      if (call.path == '/v5/url') {
        return <String, dynamic>{'status': 2};
      }
      if (call.host == 'trackercdn.kugou.com') {
        return <String, dynamic>{'status': 0, 'error': '2'};
      }
      fail('未预期的请求 ${call.uri}');
    });
    final fmTrack = _vipTrack(
      ticket: const KugouAuthTicket(
        auth: 'FM_AUTH',
        openTime: 777777,
        moduleId: 52,
      ),
    ).copyWith(cloudAudioId: 794064241, kugouHqHash: 'HQHASH');
    final client = KugouClient(http: http, store: store, authSource: auth);

    final result = await client.resolveWithQuality(
      fmTrack,
      AudioQualityPreference.high,
    );

    expect(result.url, 'https://cdn.test/fm-fallback-320.mp3');
    expect(result.bitrate, 320000);
    expect(client.resolveTrace, contains('FM 曲库匹配: 已对齐正式曲库 ID'));
    expect(trackerIds, contains('493750243'));
    expect(trackerIds, contains('794064241'), reason: '对齐失败后要回退原始 FM 曲目');
  });
}
