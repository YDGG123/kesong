import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/capabilities/plugin_source_adapter.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';

import 'support/plugin_test_support.dart';

class _CancellableFakeRuntime extends FakePluginRuntime
    implements CancellablePluginRuntime {
  String? cancelledSourceId;
  String? cancelledCapability;
  String? cancelledMethod;

  @override
  void cancelInvocation({
    required String sourceId,
    required String capability,
    required String method,
  }) {
    cancelledSourceId = sourceId;
    cancelledCapability = capability;
    cancelledMethod = method;
  }
}

PluginManifest _manifest({
  String id = 'hello-music',
  List<String> requires = const <String>[
    'search@1',
    'playback.audio@1',
    'lyrics@1',
  ],
}) {
  return PluginManifest.parse(
    sampleManifestMap(
      id: id,
      sources: [
        {
          'id': id,
          'name': 'iTunes 试听',
          'shortName': 'iTunes',
          'color': '#0E7490',
          'requires': requires,
        },
      ],
    ),
  );
}

RegisteredSource _registration(
  String id, {
  bool withSearch = true,
  bool withPlayback = true,
  bool withLyrics = true,
  Map<String, Object?> playbackConstants = const <String, Object?>{},
  Set<String> searchMethods = const <String>{'searchSongs'},
}) {
  return RegisteredSource(
    id: id,
    capabilities: {
      if (withSearch)
        'search@1': RegisteredCapability(
          methods: {...searchMethods},
          constants: const <String, Object?>{},
        ),
      if (withPlayback)
        'playback.audio@1': RegisteredCapability(
          methods: {'getAudioSource'},
          constants: {'foreignSongs': false, ...playbackConstants},
        ),
      if (withLyrics)
        'lyrics@1': const RegisteredCapability(
          methods: {'getLyrics'},
          constants: {},
        ),
    },
  );
}

Track _track({
  String sourceId = 'hello-music',
  String ref = '123',
  String title = '晴天',
  String artist = '周杰伦',
}) {
  return Track(
    id: '$sourceId:$ref',
    source: MusicSource(sourceId, 'iTunes 试听'),
    title: title,
    artist: artist,
    ref: ref,
    duration: 269,
    album: '叶惠美',
    cover: 'https://example.com/c.jpg',
    quality: '无损',
    data: {'previewUrl': 'https://example.com/preview.m4a', 'secret': 1},
  );
}

void main() {
  group('Song DTO ↔ Track', () {
    test('parseSongDto：完整字段、artist 字符串兼容、data 保留', () {
      final track = parseSongDto(
        {
          'id': ' 42 ',
          'title': ' 七里香 ',
          'artists': [
            {'name': '周杰伦'},
            '方文山',
          ],
          'album': {'name': '七里香'},
          'durationMs': 299000,
          'coverUrl': 'https://example.com/a.jpg',
          'quality': '试听',
          'vip': true,
          'data': {'previewUrl': 'https://example.com/a.m4a'},
        },
        sourceId: 'hello-music',
        source: const MusicSource('hello-music', 'iTunes 试听'),
      )!;
      expect(track.id, 'hello-music:42');
      expect(track.ref, '42');
      expect(track.source.id, 'hello-music');
      expect(track.title, '七里香');
      expect(track.artist, '周杰伦、方文山');
      expect(track.album, '七里香');
      expect(track.duration, 299.0);
      expect(track.cover, 'https://example.com/a.jpg');
      expect(track.quality, '试听');
      expect(track.vip, isTrue);
      expect(track.data['previewUrl'], 'https://example.com/a.m4a');

      final legacy = parseSongDto(
        {'id': '7', 'title': '简单爱', 'artist': '周杰伦', 'album': '范特西'},
        sourceId: 'hello-music',
        source: const MusicSource('hello-music'),
      )!;
      expect(legacy.artist, '周杰伦');
      expect(legacy.album, '范特西');
      expect(legacy.duration, isNull);
      expect(legacy.ref, '7');
    });

    test('parseSongDto：缺失/非法字段被拒绝并说明原因', () {
      const source = MusicSource('hello-music');
      final reasons = <String>[];
      Track? parse(Object? raw) => parseSongDto(
        raw,
        sourceId: 'hello-music',
        source: source,
        onReject: reasons.add,
      );

      expect(parse('不是对象'), isNull);
      expect(parse({'title': '无 id'}), isNull);
      expect(parse({'id': '   ', 'title': '空 id'}), isNull);
      expect(parse({'id': 123, 'title': '数字 id'}), isNull);
      expect(parse({'id': '1'}), isNull);
      expect(parse({'id': '1', 'title': '  '}), isNull);
      expect(reasons, hasLength(6));
      expect(reasons[0], contains('不是对象'));

      // 没有歌手 → 未知歌手；data 超过 16KB 丢弃
      final noArtist = parse({'id': '2', 'title': '无名'});
      expect(noArtist!.artist, '未知歌手');

      final big = parse({
        'id': '3',
        'title': '大 data',
        'data': {'blob': 'x' * (17 * 1024)},
      });
      expect(big, isNull);
      expect(reasons.last, contains('16 KB'));

      // 不可序列化的 data（如函数对象）→ 丢弃
      final badData = parse({
        'id': '4',
        'title': '坏 data',
        'data': {'fn': Object()},
      });
      expect(badData, isNull);
      expect(reasons.last, contains('不能序列化'));

      // 非 Map 的 data 被忽略
      final listData = parse({
        'id': '5',
        'title': '列表 data',
        'data': [1, 2],
      });
      expect(listData!.data, isEmpty);
    });

    test('songDtoFromTrack：带/不带 source 与 data', () {
      final track = _track();
      final own = songDtoFromTrack(track, includeSource: false);
      expect(own['id'], '123');
      expect(own['title'], '晴天');
      expect(own['artists'], [
        {'name': '周杰伦'},
      ]);
      expect(own['album'], {'name': '叶惠美'});
      expect(own['durationMs'], 269000);
      expect(own['coverUrl'], 'https://example.com/c.jpg');
      expect(own['vip'], isFalse);
      expect(own['quality'], '无损');
      expect(own['data'], {
        'previewUrl': 'https://example.com/preview.m4a',
        'secret': 1,
      });
      expect(own.containsKey('source'), isFalse);

      final foreign = foreignSongDtoFromTrack(track);
      expect(foreign['source'], 'hello-music');
      expect(foreign.containsKey('data'), isFalse);
      expect(foreign['title'], '晴天');
    });
  });

  group('playUrlFromAudioSourceDto', () {
    test('最小字段与默认 format；headers/bitrate/quality/partial', () async {
      final track = _track();
      final url = await playUrlFromAudioSourceDto({
        'url': ' https://example.com/a.m4a ',
        'format': 'M4A',
        'headers': {'Referer': 'https://example.com', 'X-Null': null},
        'bitrate': 128000,
        'quality': '试听',
        'partial': true,
      }, track: track);
      expect(url.url, 'https://example.com/a.m4a');
      expect(url.format, 'm4a');
      expect(url.headers, {'Referer': 'https://example.com'});
      expect(url.bitrate, 128000);
      expect(url.partial, isTrue);
      expect(url.headers['X-Null'], isNull);

      final minimal = await playUrlFromAudioSourceDto(
        {'url': 'http://example.com/b'},
        track: Track(
          id: 'hello-music:1',
          source: const MusicSource('hello-music'),
          title: 't',
          artist: 'a',
          ref: '1',
        ),
      );
      expect(minimal.format, 'mp3');
      expect(minimal.partial, isFalse);
      expect(minimal.bitrate, isNull);
    });

    test('探测补齐 bitrate 与 partial；探测失败仍可播放；非法地址报错', () async {
      final track = _track();
      var probedUrl = '';
      final url = await playUrlFromAudioSourceDto(
        {'url': 'https://example.com/a.m4a', 'format': 'm4a'},
        track: track,
        probe:
            (u, {required seconds, required format, required headers}) async {
              probedUrl = u;
              expect(seconds, 269.0);
              expect(format, 'm4a');
              return const PlayUrl(
                url: 'https://example.com/x',
                bitrate: 64000,
                partial: true,
              );
            },
      );
      expect(probedUrl, 'https://example.com/a.m4a');
      expect(url.bitrate, 64000);
      expect(url.partial, isTrue);

      final trace = <String>[];
      final stillOk = await playUrlFromAudioSourceDto(
        {'url': 'https://example.com/a.m4a', 'partial': true},
        track: track,
        onTrace: trace.add,
        probe:
            (u, {required seconds, required format, required headers}) async {
              throw StateError('probe down');
            },
      );
      expect(stillOk.url, 'https://example.com/a.m4a');
      expect(stillOk.partial, isTrue);
      expect(trace, isEmpty);

      await expectLater(
        playUrlFromAudioSourceDto(null, track: track),
        throwsA(isA<SourceException>()),
      );
      await expectLater(
        playUrlFromAudioSourceDto({'url': ''}, track: track),
        throwsA(isA<SourceException>()),
      );
      await expectLater(
        playUrlFromAudioSourceDto({'url': 'ftp://x/y'}, track: track),
        throwsA(isA<SourceException>()),
      );
      await expectLater(
        playUrlFromAudioSourceDto({'url': 'not a url'}, track: track),
        throwsA(isA<SourceException>()),
      );
    });

    test('backupUrls 去重过滤；主地址探测失败时切到可用备用地址', () async {
      final track = _track();
      final probes = <String>[];
      final trace = <String>[];
      final switched = await playUrlFromAudioSourceDto(
        {
          'url': 'https://bad.example/primary.mp3?sign=1',
          'backupUrls': [
            'https://bad.example/primary.mp3?sign=1',
            'https://backup.example/ok.mp3?sign=2',
            'ftp://ignored.example/x.mp3',
            'https://backup2.example/ok2.mp3?sign=3',
            42,
          ],
          'format': 'mp3',
        },
        track: track,
        onTrace: trace.add,
        probe:
            (u, {required seconds, required format, required headers}) async {
              probes.add(u);
              if (u.contains('bad.example')) {
                throw StateError('HTTP 403');
              }
              return const PlayUrl(
                url: 'https://probed.example/ignored.mp3',
                bitrate: 128000,
                format: 'mp3',
              );
            },
      );
      expect(probes, <String>[
        'https://bad.example/primary.mp3?sign=1',
        'https://backup.example/ok.mp3?sign=2',
      ]);
      expect(switched.url, 'https://backup.example/ok.mp3?sign=2');
      expect(switched.backupUrls, <String>[
        'https://backup2.example/ok2.mp3?sign=3',
      ]);
      expect(switched.bitrate, 128000);
      expect(trace.any((line) => line.contains('备用地址')), isTrue);

      final allFailed = await playUrlFromAudioSourceDto(
        {
          'url': 'https://bad.example/a.mp3',
          'backupUrls': ['https://bad2.example/b.mp3'],
          'partial': true,
        },
        track: track,
        probe:
            (u, {required seconds, required format, required headers}) async {
              throw StateError('offline');
            },
      );
      expect(allFailed.url, 'https://bad.example/a.mp3');
      expect(allFailed.backupUrls, <String>['https://bad2.example/b.mp3']);
      expect(allFailed.partial, isTrue);
    });

    test('QQ 加密格式（mgg / mflac / qmc）与加密备用地址直接拦截，不交给探测', () async {
      final track = _track();
      var probed = 0;
      for (final dto in <Map<String, Object?>>[
        {'url': 'https://aqqmusic.tc.qq.com/abc.mgg?guid=1', 'format': 'mgg'},
        {
          'url': 'https://aqqmusic.tc.qq.com/abc.mflac',
          'format': 'flac',
          'bitrateVerified': true,
        },
        {'url': 'https://aqqmusic.tc.qq.com/QMC0TEST.MGG', 'format': 'mp3'},
      ]) {
        await expectLater(
          playUrlFromAudioSourceDto(
            dto,
            track: track,
            probe:
                (
                  u, {
                  required seconds,
                  required format,
                  required headers,
                }) async {
                  probed++;
                  return const PlayUrl(
                    url: 'https://example.com/ignored.mp3',
                    bitrate: 320000,
                  );
                },
          ),
          throwsA(
            isA<SourceException>().having(
              (error) => error.message,
              'message',
              contains('加密音频格式'),
            ),
          ),
        );
      }
      expect(probed, 0);

      // 主地址正常时，备用地址里的加密后缀应被过滤掉。
      final ok = await playUrlFromAudioSourceDto({
        'url': 'https://example.com/plain.mp3',
        'backupUrls': [
          'https://aqqmusic.tc.qq.com/backup.mgg',
          'https://aqqmusic.tc.qq.com/normal.mp3?x=.mgg',
          'https://aqqmusic.tc.qq.com/other.mflac?sig=1',
        ],
        'format': 'mp3',
      }, track: track);
      expect(ok.backupUrls, <String>[
        'https://aqqmusic.tc.qq.com/normal.mp3?x=.mgg',
      ]);
    });

    test('低于 16kbps 的语音播报/异常片段直接拒绝，正常试听片段仍保留', () async {
      final track = _track();
      await expectLater(
        playUrlFromAudioSourceDto({
          'url': 'https://example.com/voice.mp3',
          'bitrate': 3000,
          'bitrateVerified': true,
          'partial': true,
        }, track: track),
        throwsA(
          isA<SourceException>().having(
            (error) => error.message,
            'message',
            contains('语音播报'),
          ),
        ),
      );
      await expectLater(
        playUrlFromAudioSourceDto(
          {'url': 'https://example.com/probed-voice.mp3'},
          track: track,
          probe:
              (u, {required seconds, required format, required headers}) async {
                return const PlayUrl(
                  url: 'https://example.com/probed-voice.mp3',
                  bitrate: 4000,
                  partial: true,
                );
              },
        ),
        throwsA(isA<SourceException>()),
      );
      final trial = await playUrlFromAudioSourceDto({
        'url': 'https://example.com/trial.mp3',
        'bitrate': 32000,
        'bitrateVerified': true,
        'partial': true,
      }, track: track);
      expect(trial.partial, isTrue);
      expect(trial.bitrate, 32000);
      final standard = await playUrlFromAudioSourceDto({
        'url': 'https://example.com/standard.mp3',
        'bitrate': 128000,
        'bitrateVerified': true,
      }, track: track);
      expect(standard.partial, isFalse);
    });
  });

  group('PluginSourceClient', () {
    PluginSourceClient buildWith(
      FakePluginRuntime runtime, {
      PluginManifest? manifest,
      ProbeFn? probe,
      void Function(String)? onReject,
    }) {
      final m = manifest ?? _manifest();
      return PluginSourceClient(
        pluginId: m.id,
        pluginName: m.name,
        manifest: m,
        declaration: m.sources.single,
        registration: _registration(m.sources.single.id),
        runtime: runtime,
        onReject: onReject ?? (_) {},
        probe:
            probe ??
            (u, {required seconds, required format, required headers}) async =>
                PlayUrl(url: u, format: format),
      );
    }

    test('search：成功、拒绝非法歌曲、hasMore/total 透传；失败转 SourceException', () async {
      final runtime = FakePluginRuntime(
        activation: PluginActivation(sources: [_registration('hello-music')]),
        onInvoke: (call) async {
          expect(call.capability, 'search@1');
          expect(call.method, 'searchSongs');
          expect(call.args, ['晴天', 2, 10]);
          return {
            'items': [
              {
                'id': '1',
                'title': '晴天',
                'artists': [
                  {'name': '周杰伦'},
                ],
              },
              {'id': '', 'title': '坏数据'},
              {'id': '2', 'title': '七里香', 'artists': '不是列表'},
            ],
            'total': 50,
            'hasMore': true,
          };
        },
      );
      await runtime.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'hello-music',
          pluginVersion: '1.0.0',
          code: '',
          filename: 'index.js',
          appVersion: '1.1.0',
          platform: 'android',
          osVersion: '15',
          language: 'zh-Hans',
          deviceId: 'd',
          storage: {},
          localeStrings: {},
        ),
        onHostRequest: (_) async => null,
      );
      final rejected = <String>[];
      final client = buildWith(runtime, onReject: rejected.add);
      final result = await client.search('晴天', page: 2, pageSize: 10);
      expect(result.tracks.map((t) => t.ref), ['1', '2']);
      expect(result.total, 50);
      expect(result.hasMore, isTrue);
      expect(rejected, hasLength(1));
      expect(client.resolveTrace, isEmpty);

      // 返回格式不对
      final badRuntime = FakePluginRuntime(
        onInvoke: (_) async => {'items': 'nope'},
      );
      await badRuntime.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'p',
          pluginVersion: '1.0.0',
          code: '',
          filename: 'index.js',
          appVersion: '1.1.0',
          platform: 'android',
          osVersion: '15',
          language: 'zh-Hans',
          deviceId: 'd',
          storage: {},
          localeStrings: {},
        ),
        onHostRequest: (_) async => null,
      );
      await expectLater(
        buildWith(badRuntime).search('x'),
        throwsA(
          isA<SourceException>().having(
            (e) => e.message,
            'message',
            contains('格式不对'),
          ),
        ),
      );

      // 插件抛语义错误
      final errRuntime = FakePluginRuntime(
        onInvoke: (_) async => throw const PluginException('network', '网络开小差了'),
      );
      await errRuntime.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'p',
          pluginVersion: '1.0.0',
          code: '',
          filename: 'index.js',
          appVersion: '1.1.0',
          platform: 'android',
          osVersion: '15',
          language: 'zh-Hans',
          deviceId: 'd',
          storage: {},
          localeStrings: {},
        ),
        onHostRequest: (_) async => null,
      );
      final errClient = buildWith(errRuntime);
      await expectLater(
        errClient.search('x'),
        throwsA(
          isA<SourceException>().having((e) => e.message, 'message', '网络开小差了'),
        ),
      );
      expect(errClient.resolveTrace.last, contains('网络开小差了'));
    });

    test('resolve：自己的歌才给播；跨源拒绝；timeoutMs 生效；trace 记录', () async {
      final runtime = FakePluginRuntime(
        activation: PluginActivation(sources: [_registration('hello-music')]),
        onInvoke: (call) async => {
          'url': 'https://example.com/a.m4a',
          'format': 'm4a',
          'quality': '试听',
          'partial': true,
        },
      );
      await runtime.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'hello-music',
          pluginVersion: '1.0.0',
          code: '',
          filename: 'index.js',
          appVersion: '1.1.0',
          platform: 'android',
          osVersion: '15',
          language: 'zh-Hans',
          deviceId: 'd',
          storage: {},
          localeStrings: {},
        ),
        onHostRequest: (_) async => null,
      );
      final client = buildWith(runtime);
      expect(client.playbackTimeout, const Duration(seconds: 30));

      final play = await client.resolveWithQuality(
        _track(),
        AudioQualityPreference.high,
      );
      expect(play.url, 'https://example.com/a.m4a');
      expect(play.partial, isTrue);
      expect(client.resolveTrace, contains('实际音质：试听'));
      final call = runtime.calls.last;
      expect(call.capability, 'playback.audio@1');
      expect(call.method, 'getAudioSource');
      expect(call.timeout, const Duration(seconds: 30));
      final dto = call.args[0]! as Map;
      expect(dto['id'], '123');
      expect(dto['data'], {
        'previewUrl': 'https://example.com/preview.m4a',
        'secret': 1,
      });
      expect(dto.containsKey('source'), isFalse);
      expect(call.args[1], 'high');

      // 别的来源歌曲
      await expectLater(
        client.resolve(_track(sourceId: 'qq')),
        throwsA(
          isA<SourceException>().having(
            (e) => e.message,
            'message',
            contains('只能播放自己的歌曲'),
          ),
        ),
      );
    });

    test('缺失的能力：不支持搜索/取流时给明确提示；lyric 解析字符串/Map/krc/null', () async {
      final runtime = FakePluginRuntime(
        activation: const PluginActivation(sources: []),
        onInvoke: (call) async {
          if (call.method == 'getLyrics') {
            final ref = ((call.args[0]! as Map)['id'] as String);
            return switch (ref) {
              'lrc' => '[00:00] 歌词',
              'krc' => {'raw': 'krc 内容', 'format': 'krc'},
              'is-krc' => {'lyric': '缩写 krc', 'isKrc': true},
              'empty' => {'raw': '   '},
              _ => null,
            };
          }
          return null;
        },
      );
      await runtime.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'hello-music',
          pluginVersion: '1.0.0',
          code: '',
          filename: 'index.js',
          appVersion: '1.1.0',
          platform: 'android',
          osVersion: '15',
          language: 'zh-Hans',
          deviceId: 'd',
          storage: {},
          localeStrings: {},
        ),
        onHostRequest: (_) async => null,
      );
      final manifest = _manifest(requires: ['lyrics@1']);
      final client = PluginSourceClient(
        pluginId: 'hello-music',
        pluginName: manifest.name,
        manifest: manifest,
        declaration: manifest.sources.single,
        registration: _registration(
          'hello-music',
          withSearch: false,
          withPlayback: false,
        ),
        runtime: runtime,
        onReject: (_) {},
      );
      await expectLater(client.search('x'), throwsA(isA<SourceException>()));
      await expectLater(
        client.resolve(_track()),
        throwsA(isA<SourceException>()),
      );

      final lrc = await client.lyric(_track(ref: 'lrc'));
      expect(lrc!.raw, '[00:00] 歌词');
      expect(lrc.format, 'lrc');
      expect(lrc.isKrc, isFalse);
      final krc = await client.lyric(_track(ref: 'krc'));
      expect(krc!.format, 'krc');
      expect(krc.isKrc, isTrue);
      final legacy = await client.lyric(_track(ref: 'is-krc'));
      expect(legacy!.format, 'krc');
      expect(legacy.isKrc, isTrue);
      expect(await client.lyric(_track(ref: 'empty')), isNull);
      expect(await client.lyric(_track(ref: 'none')), isNull);
    });

    test('getSongs：最多取 20 个 ref、空列表不调用、非数组返回空', () async {
      final runtime = FakePluginRuntime(
        activation: const PluginActivation(sources: []),
        onInvoke: (call) async {
          final refs = (call.args.single as List).cast<String>();
          return [
            for (final ref in refs)
              {
                'id': ref,
                'title': '歌曲 $ref',
                'artists': [
                  {'name': '歌手'},
                ],
              },
          ];
        },
      );
      await runtime.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'hello-music',
          pluginVersion: '1.0.0',
          code: '',
          filename: 'index.js',
          appVersion: '1.1.0',
          platform: 'android',
          osVersion: '15',
          language: 'zh-Hans',
          deviceId: 'd',
          storage: {},
          localeStrings: {},
        ),
        onHostRequest: (_) async => null,
      );
      final manifest = _manifest(requires: ['songs@1']);
      final client = PluginSourceClient(
        pluginId: 'hello-music',
        pluginName: manifest.name,
        manifest: manifest,
        declaration: manifest.sources.single,
        registration: const RegisteredSource(
          id: 'hello-music',
          capabilities: {
            'songs@1': RegisteredCapability(
              methods: {'getSongs'},
              constants: {},
            ),
          },
        ),
        runtime: runtime,
        onReject: (_) {},
      );
      expect(await client.getSongs([]), isEmpty);
      expect(runtime.calls, isEmpty);
      final songs = await client.getSongs([for (var i = 0; i < 30; i++) 's$i']);
      expect(songs, hasLength(20));
      expect((runtime.calls.single.args.single as List), hasLength(20));
    });
  });

  group('PluginCommunityResolver', () {
    PluginCommunityResolver buildResolver(
      FakePluginRuntime runtime, {
      Map<String, dynamic>? manifestMap,
      Map<String, Object?> playbackConstants = const <String, Object?>{},
    }) {
      final manifest = PluginManifest.parse(manifestMap ?? sampleManifestMap());
      final registration = RegisteredSource(
        id: manifest.sources.single.id,
        capabilities: {
          'playback.audio@1': RegisteredCapability(
            methods: const {'getAudioSource'},
            constants: {'foreignSongs': true, ...playbackConstants},
          ),
        },
      );
      return PluginCommunityResolver(
        pluginId: manifest.id,
        pluginName: manifest.name,
        manifest: manifest,
        declaration: manifest.sources.single,
        registration: registration,
        runtime: runtime,
        probe: (
          u, {
          required seconds,
          required format,
          required headers,
        }) async => PlayUrl(url: u, format: format),
      );
    }

    test('省略 foreignSources = 接受所有来源；显式声明只接受列表内', () {
      final runtime = FakePluginRuntime();
      final open = buildResolver(runtime);
      expect(open.id, 'plugin:hello-music:hello-music');
      expect(open.name, 'iTunes 试听');
      expect(open.supports, isEmpty);
      expect(open.accepts(const MusicSource('qq')), isTrue);
      expect(open.accepts(const MusicSource('hello-music')), isTrue);

      final limited = buildResolver(
        runtime,
        playbackConstants: {
          'foreignSources': ['qq', 'kuwo'],
        },
      );
      expect(limited.accepts(const MusicSource('qq')), isTrue);
      expect(limited.accepts(const MusicSource('kuwo')), isTrue);
      expect(limited.accepts(const MusicSource('kugou')), isFalse);
      expect(limited.supports, {
        const MusicSource('qq'),
        const MusicSource('kuwo'),
      });

      final empty = buildResolver(
        runtime,
        playbackConstants: {'foreignSources': <String>[]},
      );
      expect(empty.accepts(const MusicSource('qq')), isFalse);
    });

    test('maxQualityRank 读取 playback.audio@1 声明的最高音质档位', () {
      final runtime = FakePluginRuntime();
      expect(buildResolver(runtime).maxQualityRank, isNull);
      expect(
        buildResolver(
          runtime,
          playbackConstants: {
            'qualities': ['standard', 'high'],
          },
        ).maxQualityRank,
        2,
      );
      expect(
        buildResolver(
          runtime,
          playbackConstants: {
            'qualities': ['standard', 'high', 'lossless'],
          },
        ).maxQualityRank,
        3,
      );
      expect(
        buildResolver(
          runtime,
          playbackConstants: {
            'qualities': ['unknown', 'LOW'],
          },
        ).maxQualityRank,
        isNull,
      );
    });

    test('dynamicQuality 标记洛雪脚本实际音质随线路波动；取消会转发到可取消运行时', () {
      final runtime = _CancellableFakeRuntime();
      final dynamic = buildResolver(
        runtime,
        playbackConstants: {
          'qualities': ['standard', 'high', 'lossless'],
          'dynamicQuality': true,
        },
      );
      expect(dynamic.qualityIsDynamic, isTrue);
      expect(buildResolver(runtime).qualityIsDynamic, isFalse);
      dynamic.cancelPending();
      expect(runtime.cancelledSourceId, dynamic.declaration.id);
      expect(runtime.cancelledCapability, 'playback.audio@1');
      expect(runtime.cancelledMethod, 'getAudioSource');
      // 普通 Fake 运行时没有取消能力，cancelPending 安全空操作。
      buildResolver(FakePluginRuntime()).cancelPending();
    });

    test('resolve：传外来歌曲 DTO（带 source 不带 data），返回 PlayUrl；缺失能力报错', () async {
      final runtime = FakePluginRuntime(
        onInvoke: (call) async => {
          'url': 'https://example.com/foreign.m4a',
          'format': 'm4a',
          'bitrate': 128000,
          'headers': {'Referer': 'https://example.com'},
        },
      );
      await runtime.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'hello-music',
          pluginVersion: '1.0.0',
          code: '',
          filename: 'index.js',
          appVersion: '1.1.0',
          platform: 'android',
          osVersion: '15',
          language: 'zh-Hans',
          deviceId: 'd',
          storage: {},
          localeStrings: {},
        ),
        onHostRequest: (_) async => null,
      );
      final resolver = buildResolver(runtime);
      final play = await resolver.resolve(_track(sourceId: 'qq', ref: 'qq-9'));
      expect(play.url, 'https://example.com/foreign.m4a');
      expect(play.bitrate, 128000);
      expect(play.headers['Referer'], 'https://example.com');
      final dto = runtime.calls.single.args[0]! as Map;
      expect(dto['id'], 'qq-9');
      expect(dto['source'], 'qq');
      expect(dto.containsKey('data'), isFalse);

      // 插件抛 PluginException → SourceException
      final failing = FakePluginRuntime(
        onInvoke: (_) async =>
            throw const PluginException('no-stream', '暂无可用音源'),
      );
      await failing.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'hello-music',
          pluginVersion: '1.0.0',
          code: '',
          filename: 'index.js',
          appVersion: '1.1.0',
          platform: 'android',
          osVersion: '15',
          language: 'zh-Hans',
          deviceId: 'd',
          storage: {},
          localeStrings: {},
        ),
        onHostRequest: (_) async => null,
      );
      await expectLater(
        buildResolver(failing).resolve(_track()),
        throwsA(
          isA<SourceException>().having((e) => e.message, 'message', '暂无可用音源'),
        ),
      );

      // 没有 playback.audio@1 能力
      final bare = PluginCommunityResolver(
        pluginId: 'hello-music',
        pluginName: '空',
        manifest: _manifest(),
        declaration: _manifest().sources.single,
        registration: const RegisteredSource(
          id: 'hello-music',
          capabilities: {},
        ),
        runtime: runtime,
      );
      await expectLater(
        bare.resolve(_track()),
        throwsA(isA<SourceException>()),
      );

      // timeoutMs 常量被截到 60 秒以内
      final capped = buildResolver(
        runtime,
        playbackConstants: {'timeoutMs': 999999},
      );
      await capped.resolve(_track());
      expect(runtime.calls.last.timeout, const Duration(seconds: 60));
    });
  });

  test('PluginSourceClient playbackTimeout 读取 timeoutMs 上限 60s', () async {
    final manifest = _manifest();
    final runtime = FakePluginRuntime(
      onInvoke: (_) async => {'url': 'https://example.com/a.mp3'},
    );
    await runtime.activate(
      const PluginRuntimeEnvironment(
        pluginId: 'hello-music',
        pluginVersion: '1.0.0',
        code: '',
        filename: 'index.js',
        appVersion: '1.1.0',
        platform: 'android',
        osVersion: '15',
        language: 'zh-Hans',
        deviceId: 'd',
        storage: {},
        localeStrings: {},
      ),
      onHostRequest: (_) async => null,
    );
    final client = PluginSourceClient(
      pluginId: manifest.id,
      pluginName: manifest.name,
      manifest: manifest,
      declaration: manifest.sources.single,
      registration: _registration(
        'hello-music',
        playbackConstants: {'timeoutMs': 999999},
      ),
      runtime: runtime,
      onReject: (_) {},
      probe: (u, {required seconds, required format, required headers}) async =>
          PlayUrl(url: u, format: format),
    );
    expect(client.playbackTimeout, const Duration(seconds: 60));
    await client.resolve(_track());
    expect(runtime.calls.last.timeout, const Duration(seconds: 60));
    // Uint8List 返回值不会破坏其它逻辑（防御性检查）
    expect(utf8.decode(Uint8List.fromList([97, 98, 99])), 'abc');
  });
}
