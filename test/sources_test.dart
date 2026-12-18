import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/kuwo_client.dart';
import 'package:kesong/features/player/data/lyric_fallback.dart';
import 'package:kesong/features/player/data/moe_http.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/qq_client.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';

typedef _Handler = Future<void> Function(HttpRequest request);

Future<HttpServer> _serve(_Handler handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try {
      await handler(request);
    } catch (_) {
      request.response.statusCode = 500;
      await request.response.close();
    }
  });
  addTearDown(() async {
    await server.close(force: true);
  });
  return server;
}

String _base(HttpServer server) => 'http://127.0.0.1:${server.port}';

Future<void> _json(HttpRequest request, Object body) async {
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(body));
  await request.response.close();
}

Future<void> _audio(
  HttpRequest request, {
  required int total,
  String type = 'audio/mpeg',
}) async {
  expect(request.headers.value('range'), 'bytes=0-1023');
  request.response.statusCode = 206;
  request.response.headers.set('content-type', type);
  request.response.headers.set('content-range', 'bytes 0-1023/$total');
  request.response.headers.contentLength = 1024;
  request.response.add(List<int>.filled(1024, 0));
  await request.response.close();
}

const Track _qqTrack = Track(
  id: 'qq:mid1',
  source: MusicSource.qq,
  title: '稻香',
  artist: '周杰伦',
  ref: 'mid1',
  duration: 223,
);

const Track _kuwoTrack = Track(
  id: 'kuwo:rid',
  source: MusicSource.kuwo,
  title: '稻香',
  artist: '周杰伦',
  ref: 'rid',
  duration: 223,
);

Track _kuwoTrackWith(String ref) => Track(
  id: 'kuwo:$ref',
  source: MusicSource.kuwo,
  title: '稻香',
  artist: '周杰伦',
  ref: ref,
  duration: 223,
);

void main() {
  test('QQ 搜索：解析歌曲、歌手、专辑、VIP、音质与分页参数', () async {
    final server = await _serve((request) async {
      expect(request.uri.path, '/search');
      expect(request.uri.queryParameters['w'], '稻香');
      expect(request.uri.queryParameters['p'], '2');
      expect(request.uri.queryParameters['n'], '10');
      expect(request.headers.value('referer'), 'https://y.qq.com/');
      await _json(request, <String, Object>{
        'code': 0,
        'data': <String, Object>{
          'song': <String, Object>{
            'totalnum': 123,
            'list': <Object>[
              <String, Object>{
                'songmid': 'mid1',
                'songname': '稻香',
                'singer': <Object>[
                  <String, Object>{'name': '周杰伦'},
                ],
                'albumname': '魔杰座',
                'albummid': 'alb1',
                'interval': 223,
                'sizeflac': 100,
                'pay': <String, Object>{'payplay': 1},
              },
              <String, Object>{
                'songmid': 'mid2',
                'songname': '晴天',
                'singer': <Object>[
                  <String, Object>{'name': '周杰伦', 'mid': 'singer2'},
                  <String, Object>{'name': '某人', 'mid': ''},
                ],
                'albumname': '',
                'albummid': '',
                'interval': '269',
                'size320': 5000,
                'pay': <String, Object>{'payplay': 0},
              },
              <String, Object>{
                'songmid': 'mid3',
                'songname': '无封面',
                'singer': <Object>[
                  <String, Object>{'name': '某人'},
                ],
                'albumname': '',
                'albummid': '',
                'interval': '30',
                'pay': <String, Object>{'payplay': 0},
              },
            ],
          },
        },
      });
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = QqClient(
      http: http,
      searchEndpoint: Uri.parse('${_base(server)}/search'),
    );

    final result = await client.search('稻香', page: 2, pageSize: 10);

    expect(result.total, 123);
    expect(result.tracks, hasLength(3));
    final first = result.tracks[0];
    expect(first.id, 'qq:mid1');
    expect(first.source, MusicSource.qq);
    expect(first.title, '稻香');
    expect(first.artist, '周杰伦');
    expect(first.album, '魔杰座');
    expect(first.duration, 223);
    expect(first.quality, 'flac');
    expect(first.vip, isTrue);
    expect(
      first.cover,
      'https://y.qq.com/music/photo_new/T002R300x300M000alb1.jpg',
    );
    final second = result.tracks[1];
    expect(second.artist, '周杰伦、某人');
    expect(second.album, isNull);
    expect(
      second.cover,
      'https://y.qq.com/music/photo_new/T001R300x300M000singer2.jpg',
    );
    expect(second.duration, 269);
    expect(second.quality, '320k');
    expect(second.vip, isFalse);
    final third = result.tracks[2];
    expect(third.cover, isNull);
  });

  test('QQ 取流：拼 https 直链、记录诊断，会员曲给出中文原因', () async {
    var vip = false;
    String? requestedMid;
    final server = await _serve((request) async {
      expect(request.method, 'POST');
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      requestedMid =
          ((body as Map)['req_0'] as Map)['param']['songmid'][0] as String;
      if (vip) {
        await _json(request, <String, Object>{
          'req_0': <String, Object>{
            'data': <String, Object>{
              'midurlinfo': <Object>[
                <String, Object>{'purl': '', 'result': 104003},
              ],
            },
          },
        });
        return;
      }
      await _json(request, <String, Object>{
        'req_0': <String, Object>{
          'data': <String, Object>{
            'sip': <String>['http://aqqmusic.tc.qq.com/'],
            'midurlinfo': <Object>[
              <String, Object>{'purl': 'M500abc.mp3?vkey=1'},
            ],
          },
        },
      });
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = QqClient(
      http: http,
      vkeyEndpoint: Uri.parse('${_base(server)}/vkey'),
    );

    final play = await client.resolve(_qqTrack);
    expect(requestedMid, 'mid1');
    expect(play.url, 'https://aqqmusic.tc.qq.com/M500abc.mp3?vkey=1');
    expect(play.format, 'm4a');
    expect(play.partial, isFalse);
    expect(client.resolveTrace, <String>['qq vkey: 成功']);

    vip = true;
    await expectLater(
      client.resolve(_qqTrack),
      throwsA(
        isA<SourceException>().having(
          (error) => error.message,
          'message',
          'QQ 音乐这边要会员，放不了整首',
        ),
      ),
    );
    expect(client.resolveTrace.single, contains('会员'));
  });

  test('QQ 歌词：base64 解码为 LRC，空歌词返回 null', () async {
    var lyric = base64Encode(utf8.encode('[00:01.00]你好\n[00:03.50]世界'));
    final server = await _serve((request) async {
      expect(request.uri.queryParameters['songmid'], 'mid1');
      await _json(request, <String, Object>{'lyric': lyric});
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = QqClient(
      http: http,
      lyricEndpoint: Uri.parse('${_base(server)}/lyric'),
    );

    final fetch = await client.lyric(_qqTrack);
    expect(fetch, isNotNull);
    expect(fetch!.isKrc, isFalse);
    expect(fetch.raw, '[00:01.00]你好\n[00:03.50]世界');

    lyric = '';
    expect(await client.lyric(_qqTrack), isNull);
  });

  test('酷我搜索：解析 MUSIC_ 前缀、封面、实体与分页偏移', () async {
    final server = await _serve((request) async {
      expect(request.uri.path, '/search');
      expect(request.uri.queryParameters['all'], '稻香');
      expect(request.uri.queryParameters['pn'], '10');
      expect(request.uri.queryParameters['rn'], '10');
      await _json(request, <String, Object>{
        'TOTAL': '321',
        'abslist': <Object>[
          <String, Object>{
            'MUSICRID': 'MUSIC_440613',
            'SONGNAME': '稻香 &amp; 测试',
            'ARTIST': '周杰伦',
            'ALBUM': '魔杰座',
            'DURATION': '223',
            'web_albumpic_short': 'album/1.jpg',
            'MINFO': 'level:ff,bitrate:320,format:mp3',
          },
          <String, Object>{
            'MUSICRID': 'MUSIC_192525785',
            'SONGNAME': '稻香 (现场版)',
            'ARTIST': '周杰伦&林俊杰',
            'ALBUM': '',
            'DURATION': '230',
            'web_albumpic_short': '',
            'web_artistpic_short': '120/s4s56/58/291211030.jpg',
            'MINFO': 'bitrate:128,format:mp3',
          },
          <String, Object>{
            'MUSICRID': 'MUSIC_999',
            'SONGNAME': '无封面',
            'ARTIST': '某人',
            'ALBUM': '',
            'DURATION': '30',
            'web_albumpic_short': '',
            'web_artistpic_short': '',
            'MINFO': 'bitrate:128,format:mp3',
          },
        ],
      });
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = KuwoClient(
      http: http,
      searchEndpoint: Uri.parse('${_base(server)}/search'),
    );

    final result = await client.search('稻香', page: 2, pageSize: 10);

    expect(result.total, 321);
    expect(result.tracks, hasLength(3));
    final track = result.tracks[0];
    expect(track.id, 'kuwo:440613');
    expect(track.ref, '440613');
    expect(track.title, '稻香 & 测试');
    expect(track.artist, '周杰伦');
    expect(track.album, '魔杰座');
    expect(track.duration, 223);
    expect(track.quality, '320k');
    expect(track.cover, 'https://img1.kuwo.cn/star/albumcover/album/1.jpg');
    final live = result.tracks[1];
    expect(
      live.cover,
      'https://img1.kuwo.cn/star/starheads/500/s4s56/58/291211030.jpg',
    );
    expect(result.tracks[2].cover, isNull);
  });

  test('酷我取流：完整链接、试听片段自动标记、无地址给出原因', () async {
    late HttpServer server;
    server = await _serve((request) async {
      if (request.uri.path == '/play') {
        final rid = request.uri.queryParameters['rid'];
        switch (rid) {
          case 'MUSIC_full':
            request.response.write('${_base(server)}/audio/full.mp3');
            await request.response.close();
          case 'MUSIC_partial':
            request.response.write('${_base(server)}/audio/partial.mp3');
            await request.response.close();
          default:
            request.response.write('error: no copyright');
            await request.response.close();
        }
        return;
      }
      if (request.uri.path == '/audio/full.mp3') {
        await _audio(request, total: 2700000);
        return;
      }
      if (request.uri.path == '/audio/partial.mp3') {
        await _audio(request, total: 400000);
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = KuwoClient(
      http: http,
      playEndpoint: Uri.parse('${_base(server)}/play'),
    );

    final full = await client.resolve(_kuwoTrackWith('full'));
    expect(full.url, '${_base(server)}/audio/full.mp3');
    expect(full.partial, isFalse);
    expect(full.bitrate, 97000);
    expect(client.resolveTrace.single, contains('成功'));

    final partial = await client.resolve(_kuwoTrackWith('partial'));
    expect(partial.partial, isTrue);
    expect(partial.bitrate, 14000);
    expect(client.resolveTrace.single, contains('试听片段'));

    await expectLater(
      client.resolve(_kuwoTrackWith('none')),
      throwsA(
        isA<SourceException>().having(
          (error) => error.message,
          'message',
          contains('酷我没给播放地址'),
        ),
      ),
    );
  });

  test('酷我歌词：时间戳换算、实体解码、空列表返回 null，查询失败抛错', () async {
    var empty = false;
    var failed = false;
    final server = await _serve((request) async {
      if (failed) {
        await _json(request, <String, Object?>{
          'data': null,
          'msg': '音乐查询失败',
          'status': 301,
        });
        return;
      }
      expect(request.uri.queryParameters['musicId'], 'rid');
      expect(request.uri.queryParameters['httpsStatus'], '1');
      expect(request.uri.queryParameters['reqId'], hasLength(32));
      expect(request.headers.value('referer'), isNull);
      await _json(request, <String, Object>{
        'data': <String, Object>{
          'lrclist': empty
              ? <Object>[]
              : <Object>[
                  <String, Object>{'time': '12.34', 'lineLyric': '第一句 &amp; 你'},
                  <String, Object>{'time': '59.999', 'lineLyric': '第二句'},
                ],
        },
      });
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = KuwoClient(
      http: http,
      lyricEndpoint: Uri.parse('${_base(server)}/lyric'),
    );

    final fetch = await client.lyric(_kuwoTrack);
    expect(fetch, isNotNull);
    expect(fetch!.isKrc, isFalse);
    expect(fetch.raw, '[00:12.34]第一句 & 你\n[01:00.00]第二句');

    empty = true;
    expect(await client.lyric(_kuwoTrack), isNull);

    failed = true;
    await expectLater(
      client.lyric(_kuwoTrack),
      throwsA(
        isA<SourceException>().having(
          (error) => error.message,
          'message',
          contains('301'),
        ),
      ),
    );
  });

  test('公共歌词库兜底：传入歌名/歌手，无时间戳内容视为没查到', () async {
    var withLyric = true;
    final server = await _serve((request) async {
      expect(request.uri.path, '/lyrics');
      expect(request.uri.queryParameters['title'], '稻香');
      expect(request.uri.queryParameters['artist'], '周杰伦&林俊杰');
      request.response.headers.set('content-type', 'text/plain; charset=utf-8');
      request.response.write(
        withLyric ? '[Verse]\n[00:01.00]第一句\n[00:03.00]第二句' : '这首歌暂时没有歌词',
      );
      await request.response.close();
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final fallback = LrcApiLyricFallback(
      http: http,
      endpoint: Uri.parse('${_base(server)}/lyrics'),
    );
    const track = Track(
      id: 'kuwo:440613',
      source: MusicSource.kuwo,
      title: '稻香',
      artist: '周杰伦&林俊杰',
      ref: '440613',
    );

    final fetch = await fallback.fetch(track);
    expect(fetch, isNotNull);
    expect(fetch!.isKrc, isFalse);
    expect(fetch.raw, contains('[00:01.00]第一句'));

    withLyric = false;
    expect(await fallback.fetch(track), isNull);
  });

  test('vkeys 社区解析：高音质失败自动降级并探测完整；风控码 110001 立即停止', () async {
    var windControl = false;
    final qualities = <String>[];
    late HttpServer server;
    server = await _serve((request) async {
      if (request.uri.path == '/vkeys') {
        final quality = request.uri.queryParameters['quality']!;
        qualities.add(quality);
        if (windControl) {
          await _json(request, <String, Object>{
            'code': 110001,
            'message': '账号被风控',
          });
          return;
        }
        if (quality == '8') {
          await _json(request, <String, Object>{
            'code': 1,
            'message': '高音质不可用',
          });
          return;
        }
        await _json(request, <String, Object>{
          'code': 0,
          'data': <String, Object>{'url': '${_base(server)}/audio/a.mp3'},
        });
        return;
      }
      await _audio(request, total: 2700000);
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final resolver = QqVkeysResolver(
      http: http,
      endpoint: Uri.parse('${_base(server)}/vkeys'),
    );

    final play = await resolver.resolve(_qqTrack);
    expect(qualities, <String>['8', '4']);
    expect(play.url, '${_base(server)}/audio/a.mp3');
    expect(play.partial, isFalse);

    windControl = true;
    qualities.clear();
    await expectLater(
      resolver.resolve(_qqTrack),
      throwsA(
        isA<SourceException>().having(
          (error) => error.message,
          'message',
          contains('账号被风控'),
        ),
      ),
    );
    expect(qualities, <String>['8']);
  });

  test('海棠社区解析：无损失败降级 320，非音频响应被拒绝', () async {
    final levels = <String>[];
    var serveHtml = false;
    late HttpServer server;
    server = await _serve((request) async {
      if (request.uri.path == '/haitang') {
        final level = request.uri.queryParameters['level']!;
        levels.add(level);
        if (level == 'flac') {
          await _json(request, <String, Object>{'code': 1, 'msg': '没有无损'});
          return;
        }
        await _json(request, <String, Object>{
          'code': 200,
          'data': <String, Object>{
            'url': serveHtml
                ? '${_base(server)}/page.html'
                : '${_base(server)}/audio/b.mp3',
          },
        });
        return;
      }
      if (request.uri.path == '/page.html') {
        request.response.headers.set('content-type', 'text/html');
        request.response.write('<html></html>');
        await request.response.close();
        return;
      }
      await _audio(request, total: 2700000);
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final resolver = KuwoHaitangResolver(
      http: http,
      endpoint: Uri.parse('${_base(server)}/haitang'),
    );

    final play = await resolver.resolve(_kuwoTrack);
    expect(levels, <String>['flac', '320']);
    expect(play.format, 'mp3');
    expect(play.partial, isFalse);

    levels.clear();
    serveHtml = true;
    await expectLater(
      resolver.resolve(_kuwoTrack),
      throwsA(
        isA<SourceException>().having(
          (error) => error.message,
          'message',
          contains('返回的不是音频'),
        ),
      ),
    );
    expect(levels, <String>['flac', '320', '128']);
  });

  test('QQ 官方取流按偏好选档位：无损没有就降 320k，会员曲立即停不空耗', () async {
    final requested = <String>[];
    var vip = false;
    late HttpServer server;
    server = await _serve((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final param = (body['req_0'] as Map)['param'] as Map;
      final filename = (param['filename'] as List).first as String? ?? '';
      requested.add(filename);
      if (vip) {
        await _json(request, <String, Object>{
          'req_0': <String, Object>{
            'data': <String, Object>{
              'midurlinfo': <Object>[
                <String, Object>{'purl': '', 'result': 104003},
              ],
            },
          },
        });
        return;
      }
      if (filename.startsWith('F000')) {
        // 无损没权限：接口返回空 purl，应该继续试 320k。
        await _json(request, <String, Object>{
          'req_0': <String, Object>{
            'data': <String, Object>{
              'midurlinfo': <Object>[
                <String, Object>{'purl': '', 'result': 0},
              ],
            },
          },
        });
        return;
      }
      await _json(request, <String, Object>{
        'req_0': <String, Object>{
          'data': <String, Object>{
            'sip': <String>['http://aqqmusic.tc.qq.com/'],
            'midurlinfo': <Object>[
              <String, Object>{'purl': 'M800abc.mp3?vkey=1'},
            ],
          },
        },
      });
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = QqClient(
      http: http,
      vkeyEndpoint: Uri.parse('${_base(server)}/vkey'),
    );

    final play = await client.resolveWithQuality(
      _qqTrack,
      AudioQualityPreference.lossless,
    );
    expect(requested, <String>['F000mid1mid1.flac', 'M800mid1mid1.mp3']);
    expect(play.format, 'mp3');
    expect(play.bitrate, 320000);
    expect(client.resolveTrace.join('|'), contains('无损不可用'));
    expect(client.resolveTrace.join('|'), contains('成功（高品）'));

    requested.clear();
    vip = true;
    await expectLater(
      client.resolveWithQuality(_qqTrack, AudioQualityPreference.lossless),
      throwsA(
        isA<SourceException>().having(
          (error) => error.message,
          'message',
          contains('会员'),
        ),
      ),
    );
    expect(requested, <String>['F000mid1mid1.flac']);
  });

  test('QQ 官方标准省流只请求 M500，返回 128k mp3', () async {
    final requested = <String>[];
    late HttpServer server;
    server = await _serve((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      final param = (body['req_0'] as Map)['param'] as Map;
      requested.add((param['filename'] as List).first as String);
      await _json(request, <String, Object>{
        'req_0': <String, Object>{
          'data': <String, Object>{
            'sip': <String>['http://aqqmusic.tc.qq.com/'],
            'midurlinfo': <Object>[
              <String, Object>{'purl': 'M500abc.mp3?vkey=1'},
            ],
          },
        },
      });
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = QqClient(
      http: http,
      vkeyEndpoint: Uri.parse('${_base(server)}/vkey'),
    );

    final play = await client.resolveWithQuality(
      _qqTrack,
      AudioQualityPreference.standard,
    );
    expect(requested, <String>['M500mid1mid1.mp3']);
    expect(play.format, 'mp3');
    expect(play.bitrate, 128000);
  });

  test('酷我官方取流按偏好带 format/br；档位被拒回退默认不丢播放', () async {
    final queries = <Map<String, String>>[];
    var rejectFlac = false;
    late HttpServer server;
    server = await _serve((request) async {
      if (request.uri.path == '/play') {
        queries.add(request.uri.queryParameters);
        final format = request.uri.queryParameters['format'];
        if (rejectFlac && format == 'flac') {
          request.response.write('error: no flac');
          await request.response.close();
          return;
        }
        final file = format == 'flac' ? 'song.flac' : 'song.mp3';
        request.response.write('${_base(server)}/audio/$file');
        await request.response.close();
        return;
      }
      if (request.uri.path.endsWith('.flac')) {
        await _audio(request, total: 25087500, type: 'audio/flac');
        return;
      }
      await _audio(request, total: 8920000);
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final client = KuwoClient(
      http: http,
      playEndpoint: Uri.parse('${_base(server)}/play'),
    );

    final lossless = await client.resolveWithQuality(
      _kuwoTrack,
      AudioQualityPreference.lossless,
    );
    expect(queries.last['format'], 'flac');
    expect(queries.last['br'], 'flac');
    expect(lossless.format, 'flac');
    expect(lossless.bitrate, 900000);

    queries.clear();
    final high = await client.resolveWithQuality(
      _kuwoTrack,
      AudioQualityPreference.high,
    );
    expect(queries.single['br'], '320kmp3');
    expect(high.format, 'mp3');

    queries.clear();
    final standard = await client.resolveWithQuality(
      _kuwoTrack,
      AudioQualityPreference.standard,
    );
    expect(queries.single['br'], '128kmp3');
    expect(standard.format, 'mp3');

    queries.clear();
    rejectFlac = true;
    final fallback = await client.resolveWithQuality(
      _kuwoTrack,
      AudioQualityPreference.lossless,
    );
    expect(queries.map((query) => query['br']).toList(), <String?>[
      'flac',
      null,
    ]);
    expect(fallback.format, 'mp3');
    expect(client.resolveTrace.join('|'), contains('回退默认'));
  });

  test('社区解析器尊重音质偏好：标准省流不冲 320k/无损，档位顺序正确', () async {
    final vkeysAsked = <String>[];
    final haitangAsked = <String>[];
    late HttpServer server;
    server = await _serve((request) async {
      if (request.uri.path == '/vkeys') {
        final quality = request.uri.queryParameters['quality']!;
        vkeysAsked.add(quality);
        if (quality == '4') {
          await _json(request, <String, Object>{'code': 1, 'message': '没有'});
          return;
        }
        await _json(request, <String, Object>{
          'code': 0,
          'data': <String, Object>{'url': '${_base(server)}/audio/a.mp3'},
        });
        return;
      }
      if (request.uri.path == '/haitang') {
        final level = request.uri.queryParameters['level']!;
        haitangAsked.add(level);
        if (level == '128') {
          await _json(request, <String, Object>{'code': 1, 'msg': '没有'});
          return;
        }
        await _json(request, <String, Object>{
          'code': 200,
          'data': <String, Object>{'url': '${_base(server)}/audio/b.mp3'},
        });
        return;
      }
      await _audio(request, total: 2700000);
    });
    final http = MoeHttpClient();
    addTearDown(http.close);
    final vkeys = QqVkeysResolver(
      http: http,
      endpoint: Uri.parse('${_base(server)}/vkeys'),
    );
    final haitang = KuwoHaitangResolver(
      http: http,
      endpoint: Uri.parse('${_base(server)}/haitang'),
    );

    await vkeys.resolveWithQuality(_qqTrack, AudioQualityPreference.standard);
    expect(vkeysAsked, <String>['4', '2']);

    await vkeys.resolveWithQuality(_qqTrack, AudioQualityPreference.high);
    expect(vkeysAsked.last, '8');

    await haitang.resolveWithQuality(_kuwoTrack, AudioQualityPreference.high);
    expect(haitangAsked, <String>['320']);

    haitangAsked.clear();
    await expectLater(
      haitang.resolveWithQuality(_kuwoTrack, AudioQualityPreference.standard),
      throwsA(isA<SourceException>()),
    );
    expect(haitangAsked, <String>['128']);
  });

  test('目录取流：偏好传给支持档位的官方客户端，官方失败后传给社区解析器', () async {
    final seen = <String>[];
    final client = _PreferenceClient(seen);
    final resolver = _PreferenceResolver(seen);
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: client},
      resolvers: <CommunityResolver>[resolver],
    );

    final resolved = await catalog.resolve(
      const Track(
        id: 'kugou:h',
        source: MusicSource.kugou,
        title: '稻香',
        artist: '周杰伦',
        ref: 'h',
        duration: 223,
      ),
      preference: AudioQualityPreference.high,
    );
    expect(seen, <String>['client:high', 'resolver:high']);
    expect(resolved.resolverName, '偏好解析');
    expect(resolved.url.format, 'flac');
  });
}

class _PreferenceClient implements MusicSourceClient, QualityAwareSourceClient {
  _PreferenceClient(this.seen);

  final List<String> seen;

  @override
  MusicSource get source => MusicSource.kugou;

  @override
  List<String> get resolveTrace => const <String>[];

  @override
  Future<PlayUrl> resolve(Track track) async {
    throw const SourceException('不应该走无偏好入口');
  }

  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) async {
    seen.add('client:${preference.name}');
    throw const SourceException('官方没有');
  }

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async => const SearchResult(tracks: <Track>[], total: 0);

  @override
  Future<LyricFetch?> lyric(Track track) async => null;
}

class _PreferenceResolver implements CommunityResolver, QualityAwareResolver {
  _PreferenceResolver(this.seen);

  final List<String> seen;

  @override
  String get id => 'pref';

  @override
  String get name => '偏好解析';

  @override
  Set<MusicSource> get supports => const <MusicSource>{MusicSource.kugou};

  @override
  Future<PlayUrl> resolve(Track track) async {
    throw const SourceException('不应该走无偏好入口');
  }

  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) async {
    seen.add('resolver:${preference.name}');
    return const PlayUrl(
      url: 'https://example.test/a.flac',
      format: 'flac',
      bitrate: 999000,
    );
  }
}
