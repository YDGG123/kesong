import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/library/data/audio_export.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/player/models/track.dart';

CacheEntry _entry({
  required String id,
  required String title,
  String artist = '周杰伦',
  String file = '/fake/audio/cache.m4a',
}) {
  return CacheEntry(
    id: id,
    track: Track(
      id: id,
      source: MusicSource.kugou,
      title: title,
      artist: artist,
      ref: id.split(':').last,
      duration: 200,
    ),
    file: file,
    size: 1000 * 1000,
    addedAt: 1,
    atime: 1,
    viaSource: 'kugou',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('导出文件名', () {
    test('常见音频扩展名保留，未知/缺失/带参数回退或规范化', () {
      expect(audioExportExtension('/cache/a.flac'), 'flac');
      expect(audioExportExtension('/cache/a.MP3'), 'mp3');
      expect(audioExportExtension('/cache/a.m4a?token=1'), 'm4a');
      expect(audioExportExtension('/cache/a.ogg'), 'ogg');
      expect(audioExportExtension('/cache/a.opus'), 'opus');
      expect(audioExportExtension('/cache/a.wav'), 'wav');
      expect(audioExportExtension('/cache/a.ape'), 'ape');
      expect(audioExportExtension('/cache/a.bin'), 'm4a');
      expect(audioExportExtension('/cache/a.unknownext'), 'm4a');
      expect(audioExportExtension('/cache/noext'), 'm4a');
      expect(audioExportExtension('/cache/trailing.'), 'm4a');
      expect(audioExportExtension('.mp3'), 'm4a');
    });

    test('文件名清理非法字符、首尾空白与尾随点', () {
      expect(
        buildAudioExportName(
          artist: ' 周/杰伦: ',
          title: ' 稻*香? . ',
          sourcePath: '/cache/a.flac',
        ),
        '周 杰伦 - 稻 香.flac',
      );
      expect(
        buildAudioExportName(
          artist: 'A\\B',
          title: 'C|D"E<F>G\nH',
          sourcePath: '/cache/a.mp3',
        ),
        'A B - C D E F G H.mp3',
      );
      expect(
        buildAudioExportName(
          artist: '  ',
          title: '只有歌名',
          sourcePath: '/cache/a.bin',
        ),
        '只有歌名.m4a',
      );
      expect(
        buildAudioExportName(
          artist: '只有歌手',
          title: '...',
          sourcePath: '/cache/a.m4a',
        ),
        '只有歌手.m4a',
      );
      expect(
        buildAudioExportName(artist: '', title: '', sourcePath: '/cache/a.m4a'),
        '可颂音乐.m4a',
      );
    });

    test('超长文件名按字符（rune）截断，不切坏中文', () {
      final longTitle = '稻' * 120;
      final name = buildAudioExportName(
        artist: '周杰伦',
        title: longTitle,
        sourcePath: '/cache/a.flac',
      );
      final stem = name.substring(0, name.lastIndexOf('.'));
      expect(stem.runes.length, 90);
      expect(name.endsWith('.flac'), isTrue);
      expect(stem.contains('\uFFFD'), isFalse);
    });

    test('同批导出重名按大小写不敏感追加序号，保留各自路径', () {
      final files = buildAudioExportFiles(<CacheEntry>[
        _entry(id: 'kugou:1', title: '稻香', file: '/cache/1.flac'),
        _entry(id: 'kugou:2', title: '稻香', file: '/cache/2.flac'),
        _entry(id: 'kugou:3', title: '稻香', file: '/cache/3.flac'),
        _entry(id: 'kugou:4', title: '晴天', file: '/cache/4.mp3'),
      ]);
      expect(files.map((file) => file.name), <String>[
        '周杰伦 - 稻香.flac',
        '周杰伦 - 稻香 (2).flac',
        '周杰伦 - 稻香 (3).flac',
        '周杰伦 - 晴天.mp3',
      ]);
      expect(files.map((file) => file.path), <String>[
        '/cache/1.flac',
        '/cache/2.flac',
        '/cache/3.flac',
        '/cache/4.mp3',
      ]);
    });
  });

  group('原生导出服务调用', () {
    const channel = MethodChannel('com.yd.kesong.music/share/test_export');
    const service = KesongAudioExportService(channel: channel);
    late List<MethodCall> calls;

    setUp(() {
      calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            final args = (call.arguments as Map).cast<String, dynamic>();
            final files = args['files'] as List;
            if (files.isNotEmpty &&
                (files.first as Map)['name'] == '触发平台异常.mp3') {
              throw PlatformException(code: 'denied', message: '没有存储权限');
            }
            return <String, Object?>{'count': files.length, 'dir': '音乐/可颂音乐'};
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('传入路径与友好文件名，解析原生返回的保存目录和数量', () async {
      final receipt = await service.exportFiles(const <AudioExportFile>[
        AudioExportFile(path: '/cache/1.m4a', name: '周杰伦 - 稻香.m4a'),
        AudioExportFile(path: '/cache/2.flac', name: '周杰伦 - 晴天.flac'),
      ]);
      expect(receipt.count, 2);
      expect(receipt.directory, '音乐/可颂音乐');
      expect(calls.single.method, 'exportAudio');
      expect(calls.single.arguments, <String, Object?>{
        'files': <Map<String, String>>[
          <String, String>{'path': '/cache/1.m4a', 'name': '周杰伦 - 稻香.m4a'},
          <String, String>{'path': '/cache/2.flac', 'name': '周杰伦 - 晴天.flac'},
        ],
      });
    });

    test('平台异常转成可读提示', () async {
      await expectLater(
        service.exportFiles(const <AudioExportFile>[
          AudioExportFile(path: '/cache/x.mp3', name: '触发平台异常.mp3'),
        ]),
        throwsA(
          isA<AudioExportException>().having(
            (error) => error.message,
            'message',
            '没有存储权限',
          ),
        ),
      );
    });

    test('空文件列表直接拒绝，不调用原生通道', () async {
      await expectLater(
        service.exportFiles(const <AudioExportFile>[]),
        throwsA(
          isA<AudioExportException>().having(
            (error) => error.message,
            'message',
            '没有可导出的歌曲',
          ),
        ),
      );
      expect(calls, isEmpty);
    });

    test('原生返回缺省时按文件数兜底、目录为空', () async {
      final fallbackChannel = const MethodChannel(
        'com.yd.kesong.music/share/test_export_null',
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fallbackChannel, null),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(fallbackChannel, (call) async => null);
      final fallback = KesongAudioExportService(channel: fallbackChannel);
      final receipt = await fallback.exportFiles(const <AudioExportFile>[
        AudioExportFile(path: '/cache/1.m4a', name: 'a.m4a'),
        AudioExportFile(path: '/cache/2.m4a', name: 'b.m4a'),
      ]);
      expect(receipt.count, 2);
      expect(receipt.directory, isNull);
    });

    test('缺少原生实现时提示设备暂未接入导出能力', () async {
      final missingChannel = const MethodChannel(
        'com.yd.kesong.music/share/test_export_missing',
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(missingChannel, null),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(missingChannel, (call) async {
            throw MissingPluginException();
          });
      final missing = KesongAudioExportService(channel: missingChannel);
      await expectLater(
        missing.exportFiles(const <AudioExportFile>[
          AudioExportFile(path: '/cache/1.m4a', name: 'a.m4a'),
        ]),
        throwsA(
          isA<AudioExportException>().having(
            (error) => error.message,
            'message',
            '当前设备暂未接入导出能力',
          ),
        ),
      );
    });
  });
}
