import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/core/diagnostics/kesong_navigation_log.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/local_music/data/local_cover_fallback.dart';
import 'package:kesong/features/local_music/data/local_music_native.dart';
import 'package:kesong/features/local_music/data/local_music_paths.dart';
import 'package:kesong/features/local_music/data/local_music_repository.dart';
import 'package:kesong/features/local_music/data/local_music_tags.dart';
import 'package:kesong/features/local_music/local_music_controller.dart';
import 'package:kesong/features/local_music/local_music_models.dart';
import 'package:kesong/features/local_music/local_music_page.dart';
import 'package:kesong/features/local_music/local_playlist_controller.dart';
import 'package:kesong/features/local_music/local_playlist_models.dart';
import 'package:kesong/features/local_music/local_playlist_pages.dart';
import 'package:kesong/features/local_music/local_search_section.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/widgets/track_actions_sheet.dart';
import 'package:kesong/features/search/search_page.dart';
import 'package:kesong/features/update/update_controller.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

/// 最小可被 audio_metadata_reader 解析的 MP3 样本（ID3v2 TIT2 + USLT + MPEG 帧）。
File _writeSampleMp3(
  Directory dir,
  String name, {
  String title = 'Sample',
  String? lyric,
}) {
  List<int> synchsafe(int n) => <int>[
    (n >> 21) & 0x7f,
    (n >> 14) & 0x7f,
    (n >> 7) & 0x7f,
    n & 0x7f,
  ];
  List<int> frame(String id, List<int> body) => <int>[
    ...id.codeUnits,
    body.length >> 24,
    (body.length >> 16) & 0xff,
    (body.length >> 8) & 0xff,
    body.length & 0xff,
    0,
    0,
    ...body,
  ];

  final titleBytes = title.codeUnits;
  final frames = <int>[
    ...frame('TIT2', <int>[0, ...titleBytes]),
  ];
  if (lyric != null) {
    frames.addAll(
      frame('USLT', <int>[0, ...'eng'.codeUnits, 0, ...lyric.codeUnits]),
    );
  }
  final header = <int>[
    ...'ID3'.codeUnits,
    3,
    0,
    0,
    ...synchsafe(frames.length),
  ];
  final mpegFrame = <int>[0xff, 0xfb, 0x90, 0x00, ...List<int>.filled(413, 0)];
  final file = File('${dir.path}/$name');
  file.writeAsBytesSync(<int>[
    ...header,
    ...frames,
    for (var i = 0; i < 20; i++) ...mpegFrame,
  ], flush: true);
  return file;
}

LocalMusicTrack _track(
  String id, {
  String title = '晴天',
  String artist = '周杰伦',
  String album = '叶惠美',
  String? path,
  String ext = 'mp3',
  String coverPath = '',
}) {
  final p = path ?? '/fake/music/$fileNameOf(id, ext)';
  return LocalMusicTrack(
    id: id,
    path: p,
    fileName: p.split('/').last,
    title: title,
    artist: artist,
    album: album,
    durationMs: 200000,
    sizeBytes: 1024,
    modifiedAtMs: 1700000000000,
    extension: ext,
    coverPath: coverPath,
  );
}

String fileNameOf(String id, String ext) => 'file_$id.$ext';

class _FakeLocalNative extends LocalMusicNative {
  bool granted = true;
  List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
  Map<String, dynamic> renameResult = <String, dynamic>{};
  bool deleteResult = true;
  bool writePermission = true;
  bool libraryGranted = false;
  List<Map<String, dynamic>> libraryRows = <Map<String, dynamic>>[];
  final List<List<String>> writePermissionRequests = <List<String>>[];
  final List<String> renamedNames = <String>[];
  final List<String> deletedNativePaths = <String>[];

  @override
  Future<bool> requestPermission() async => granted;

  @override
  Future<List<Map<String, dynamic>>> scan() async => rows;

  @override
  Future<String?> coverCacheDir() async => null;

  @override
  Future<Map<String, dynamic>> renameFile({
    required String id,
    required String path,
    required String newFileName,
  }) async {
    renamedNames.add(newFileName);
    return renameResult;
  }

  @override
  Future<bool> deleteFile({required String id, required String path}) async {
    deletedNativePaths.add(path);
    return deleteResult;
  }

  String prepareMode = 'direct';
  String? prepareWorkPath;
  Map<String, dynamic>? commitResult;
  final List<String> preparedPaths = <String>[];
  final List<String> committedPaths = <String>[];
  final List<String> cancelledWorkPaths = <String>[];

  @override
  Future<({String mode, String workPath})> prepareTagEdit({
    required String id,
    required String path,
  }) async {
    preparedPaths.add(path);
    return (mode: prepareMode, workPath: prepareWorkPath ?? path);
  }

  @override
  Future<({String path, int size, int modifiedAt})> commitTagEdit({
    required String id,
    required String path,
    required String workPath,
  }) async {
    committedPaths.add(workPath);
    final raw = commitResult;
    return (
      path: '${raw?['path'] ?? path}',
      size: (raw?['size'] as int?) ?? 0,
      modifiedAt: (raw?['modifiedAt'] as int?) ?? 0,
    );
  }

  @override
  Future<void> cancelTagEdit({required String workPath}) async {
    cancelledWorkPaths.add(workPath);
  }

  @override
  Future<bool> requestWritePermission(List<Map<String, String>> items) async {
    writePermissionRequests.add(<String>[
      for (final item in items) item['path'] ?? '',
    ]);
    return writePermission;
  }

  @override
  Future<({bool granted, List<Map<String, dynamic>> items})>
  scanSystemLibrary() async {
    return (granted: libraryGranted, items: libraryRows);
  }
}

class _FakeTagService extends LocalMusicTagService {
  Map<String, LocalTagInfo> tagsToReturn = <String, LocalTagInfo>{};
  final List<String> writeCalls = <String>[];
  bool throwOnWrite = false;
  int scanTagsCalls = 0;

  @override
  Future<Map<String, LocalTagInfo>> scanTags(
    List<String> paths, {
    String? coverDirOverride,
  }) async {
    scanTagsCalls++;
    return tagsToReturn;
  }

  @override
  Future<void> writeTags({
    required String path,
    String? title,
    String? artist,
    String? album,
  }) async {
    if (throwOnWrite) throw const LocalTagException('磁盘不可写');
    writeCalls.add(path);
  }

  @override
  Future<void> deleteCover(String coverPath) async {}
}

class _FakeCoverResolver implements LocalCoverResolver {
  Map<String, String> localCovers = <String, String>{};
  String onlineCover = '';
  final List<String> extractCalls = <String>[];
  final List<String> onlineRequests = <String>[];

  @override
  Future<Map<String, String>> extractLocalCovers(List<String> paths) async {
    extractCalls.addAll(paths);
    return <String, String>{
      for (final path in paths)
        if ((localCovers[path] ?? '').isNotEmpty) path: localCovers[path]!,
    };
  }

  @override
  Future<String> fetchOnlineCover({
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    onlineRequests.add('$title|$artist');
    return onlineCover;
  }
}

class _FakeRepo implements LocalMusicRepository {
  _FakeRepo({this.initial = const <LocalMusicTrack>[]});

  List<LocalMusicTrack> initial;
  bool supportsImportValue = false;
  bool supportsFileManagementValue = true;
  LocalMusicScanOutcome? scanResult;
  int scanCalls = 0;
  Object? updateTagsError;

  @override
  bool get supportsImport => supportsImportValue;

  @override
  bool get supportsFileManagement => supportsFileManagementValue;

  bool supportsSystemLibraryValue = false;

  @override
  bool get supportsSystemLibrary => supportsSystemLibraryValue;

  LocalLibraryAuthStatus libraryAuthValue = LocalLibraryAuthStatus.unsupported;
  LocalLibraryAuthStatus requestLibraryAuthValue =
      LocalLibraryAuthStatus.unsupported;

  @override
  Future<LocalLibraryAuthStatus> libraryAuthStatus() async => libraryAuthValue;

  @override
  Future<LocalLibraryAuthStatus> requestLibraryAuthorization() async {
    libraryAuthValue = requestLibraryAuthValue;
    return requestLibraryAuthValue;
  }

  @override
  Future<LocalMusicScanOutcome> scan() async {
    scanCalls++;
    return scanResult ??
        LocalMusicScanOutcome(status: LocalMusicScanStatus.ok, tracks: initial);
  }

  @override
  Future<LocalMusicScanOutcome?> importFiles() async => null;

  int settingsCalls = 0;

  @override
  Future<void> openSettings() async {
    settingsCalls++;
  }

  @override
  Future<LocalMusicTrack> updateTags(
    LocalMusicTrack track, {
    required String title,
    String? artist,
    String? album,
  }) async {
    if (updateTagsError != null) throw updateTagsError!;
    return LocalMusicTrack(
      id: track.id,
      path: track.path,
      fileName: track.fileName,
      title: title,
      artist: artist ?? track.artist,
      album: album ?? track.album,
      durationMs: track.durationMs,
      sizeBytes: track.sizeBytes,
      modifiedAtMs: track.modifiedAtMs,
      extension: track.extension,
      coverPath: track.coverPath,
    );
  }

  @override
  Future<LocalMusicTrack> renameFile(
    LocalMusicTrack track,
    String newFileName,
  ) async {
    final clean = sanitizeFileBaseName(newFileName);
    final parent = track.path.split('/')..removeLast();
    final nextPath = '${parent.join('/')}/$clean.${track.extension}';
    return LocalMusicTrack(
      id: 'i:LocalMusic/$clean.${track.extension}',
      path: nextPath,
      fileName: '$clean.${track.extension}',
      title: track.title,
      artist: track.artist,
      album: track.album,
      durationMs: track.durationMs,
      sizeBytes: track.sizeBytes,
      modifiedAtMs: track.modifiedAtMs,
      extension: track.extension,
      coverPath: track.coverPath,
    );
  }

  @override
  Future<bool> deleteFile(LocalMusicTrack track) async => true;
}

Future<void> _flush() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Uint8List _tinyJpegBytes() => Uint8List.fromList(<int>[
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  0x00,
  0x10,
  0x4A,
  0x46,
  0x49,
  0x46,
  0x00,
  0x01,
  0x01,
  0x00,
  0x00,
  0x01,
]);

Uint8List _tinyPngBytes() => Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
]);

Future<void> _waitForCover(
  bool Function() condition, {
  int attempts = 100,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  setUp(resetKesongNavigationStateForTesting);

  group('本地音乐封面与歌词补齐', () {
    late Directory tempDir;
    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kesong_local_lyric_');
    });
    tearDown(() async {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('同目录同名 .lrc（含 BOM/大写扩展名）作为内嵌歌词缺失时的回退', () async {
      final mp3 = _writeSampleMp3(tempDir, 'no_lyric.mp3', title: '无内嵌');
      File('${tempDir.path}/no_lyric.lrc')
          .writeAsStringSync('\uFEFF[00:01.00]同目录歌词', encoding: utf8);
      final service = LocalMusicTagService();
      expect(await service.readLyric(mp3.path), contains('同目录歌词'));

      final upper = _writeSampleMp3(tempDir, 'upper.mp3', title: '大写');
      File('${tempDir.path}/upper.LRC').writeAsStringSync('[00:02.00]大写同名');
      expect(await service.readLyric(upper.path), contains('大写同名'));

      final embedded = _writeSampleMp3(
        tempDir,
        'both.mp3',
        title: 'Both',
        lyric: '[00:00.50]EmbeddedFirst',
      );
      File('${tempDir.path}/both.lrc').writeAsStringSync('[00:09.00]Sidecar');
      expect(await service.readLyric(embedded.path), contains('EmbeddedFirst'));
    });

    test('readSidecarLyric 对不存在或缺失路径返回 null', () {
      expect(readSidecarLyric('${tempDir.path}/none.mp3'), isNull);
      expect(readSidecarLyric(''), isNull);
    });

    test('fillLocalAlbumCovers 同专辑缺封面复用已有封面，空专辑不复用', () {
      final tracks = fillLocalAlbumCovers(<LocalMusicTrack>[
        _track('a', album: '叶惠美', coverPath: '/c/1.jpg'),
        _track('b', album: ' 叶惠美 '),
        _track('c', album: '八度空间'),
        _track('d', album: '', coverPath: '/c/4.jpg'),
        _track('e', album: '   '),
      ]);
      expect(tracks[0].coverPath, '/c/1.jpg');
      expect(tracks[1].coverPath, '/c/1.jpg');
      expect(tracks[2].coverPath, '');
      expect(tracks[3].coverPath, '/c/4.jpg');
      expect(tracks[4].coverPath, '');
      // 已有封面不被覆盖，输入顺序保持。
      expect(tracks.map((t) => t.id).toList(), <String>[
        'a',
        'b',
        'c',
        'd',
        'e',
      ]);
      final noCover = fillLocalAlbumCovers(<LocalMusicTrack>[
        _track('x', album: 'A'),
      ]);
      expect(noCover.single.coverPath, '');
    });

    test('libraryPersistentIdFromPath 解析系统资料库 id', () {
      expect(
        libraryPersistentIdFromPath('ipod-library://item/item.mp3?id=123456'),
        '123456',
      );
      expect(
        libraryPersistentIdFromPath('ipod-library://item/?id=abc-9#x'),
        'abc-9',
      );
      expect(libraryPersistentIdFromPath('/music/a.mp3'), isNull);
      expect(
        libraryPersistentIdFromPath('ipod-library://item/item.mp3'),
        isNull,
      );
      expect(libraryPersistentIdFromPath('ipod-library://?id='), isNull);
    });

    test('本地音乐在线补歌词设置默认开启且可关闭并持久化', () {
      final store = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      expect(AppSettings().localOnlineLyricFallback, isTrue);
      expect(
        container.read(appSettingsProvider).localOnlineLyricFallback,
        isTrue,
      );
      container
          .read(appSettingsProvider.notifier)
          .setLocalOnlineLyricFallback(false);
      expect(
        container.read(appSettingsProvider).localOnlineLyricFallback,
        isFalse,
      );
      final reloaded = AppSettings.fromJson(<String, dynamic>{
        ...const AppSettings().toJson(),
        'localOnlineLyricFallback': false,
      });
      expect(reloaded.localOnlineLyricFallback, isFalse);
      final bad = AppSettings.fromJson(<String, dynamic>{
        ...const AppSettings().toJson(),
        'localOnlineLyricFallback': 'no',
      });
      expect(bad.localOnlineLyricFallback, isTrue);
    });

    test('同目录封面回退：同名图片优先，其次 cover/folder，内嵌为空时才用', () async {
      final covers = Directory('${tempDir.path}/covers')..createSync();
      LocalMusicTagService service() =>
          LocalMusicTagService(coverDirLoader: () async => covers.path);

      // 1) 同名 png 与 cover.jpg 同时存在：同名优先。
      final dir1 = Directory('${tempDir.path}/p1')..createSync();
      final mp3_1 = _writeSampleMp3(dir1, 'song.mp3', title: 'Song1');
      final sameBytes = _tinyPngBytes();
      File('${dir1.path}/song.png').writeAsBytesSync(sameBytes);
      File('${dir1.path}/cover.jpg').writeAsBytesSync(_tinyJpegBytes());
      final map1 = await service().scanTags(<String>[
        mp3_1.path,
      ], coverDirOverride: covers.path);
      final info1 = map1[mp3_1.path]!;
      expect(info1.coverOrigin, 'sidecar');
      expect(info1.coverPath.endsWith('.png'), isTrue);
      expect(File(info1.coverPath).readAsBytesSync(), sameBytes);

      // 2) 只有 cover.jpg：回退同目录 cover.jpg。
      final dir2 = Directory('${tempDir.path}/p2')..createSync();
      final mp3_2 = _writeSampleMp3(dir2, 'other.mp3', title: 'Song2');
      final coverBytes = _tinyJpegBytes();
      File('${dir2.path}/cover.jpg').writeAsBytesSync(coverBytes);
      final map2 = await service().scanTags(<String>[
        mp3_2.path,
      ], coverDirOverride: covers.path);
      final info2 = map2[mp3_2.path]!;
      expect(info2.coverOrigin, 'sidecar');
      expect(File(info2.coverPath).readAsBytesSync(), coverBytes);

      // 3) 大写扩展名也能识别。
      final dir3 = Directory('${tempDir.path}/p3')..createSync();
      final mp3_3 = _writeSampleMp3(dir3, 'upper.mp3', title: 'Song3');
      File('${dir3.path}/upper.JPG').writeAsBytesSync(coverBytes);
      final map3 = await service().scanTags(<String>[
        mp3_3.path,
      ], coverDirOverride: covers.path);
      expect(map3[mp3_3.path]!.coverOrigin, 'sidecar');

      // 4) 没有任何封面图：保持空。
      final dir4 = Directory('${tempDir.path}/p4')..createSync();
      final mp3_4 = _writeSampleMp3(dir4, 'none.mp3', title: 'Song4');
      final map4 = await service().scanTags(<String>[
        mp3_4.path,
      ], coverDirOverride: covers.path);
      expect(map4[mp3_4.path]!.coverPath, '');
      expect(map4[mp3_4.path]!.coverOrigin, '');
    });

    test('本地音乐在线补封面设置默认开启、可关闭并宽松解析', () {
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
        ],
      );
      addTearDown(container.dispose);
      expect(AppSettings().localOnlineCoverFallback, isTrue);
      expect(
        container.read(appSettingsProvider).localOnlineCoverFallback,
        isTrue,
      );
      container
          .read(appSettingsProvider.notifier)
          .setLocalOnlineCoverFallback(false);
      expect(
        container.read(appSettingsProvider).localOnlineCoverFallback,
        isFalse,
      );
      expect(
        AppSettings.fromJson(<String, dynamic>{
          ...const AppSettings().toJson(),
          'localOnlineCoverFallback': false,
        }).localOnlineCoverFallback,
        isFalse,
      );
      expect(
        AppSettings.fromJson(<String, dynamic>{
          ...const AppSettings().toJson(),
          'localOnlineCoverFallback': 'bad',
        }).localOnlineCoverFallback,
        isTrue,
      );
    });
  });

  group('在线封面匹配与后台补齐', () {
    late Directory tempDir;
    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kesong_cover_online_');
    });
    tearDown(() async {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    MusicCatalog coverCatalog({
      String title = '晴天',
      String artist = '周杰伦',
      double? duration = 269,
      String? cover = '//img.test/cover.jpg',
    }) {
      return buildTestCatalog(
        kugou: FakeSourceClient(
          MusicSource.kugou,
          onSearch: (_) async => SearchResult(
            tracks: <Track>[
              Track(
                id: 'kugou:1',
                source: MusicSource.kugou,
                title: title,
                artist: artist,
                ref: 'ref1',
                duration: duration,
                cover: cover,
              ),
            ],
            total: 1,
          ),
        ),
        qq: FakeSourceClient(
          MusicSource.qq,
          onSearch: (_) async =>
              const SearchResult(tracks: <Track>[], total: 0),
        ),
        kuwo: FakeSourceClient(
          MusicSource.kuwo,
          onSearch: (_) async =>
              const SearchResult(tracks: <Track>[], total: 0),
        ),
      );
    }

    test('封面地址规范、图片魔数与同曲匹配规则', () {
      expect(normalizeCoverImageUri('//img.test/a.jpg')!.scheme, 'https');
      expect(normalizeCoverImageUri('http://img.test/a.jpg')!.scheme, 'http');
      expect(normalizeCoverImageUri('ftp://img.test/a.jpg'), isNull);
      expect(normalizeCoverImageUri(''), isNull);
      expect(coverImageExtension(_tinyJpegBytes()), 'jpg');
      expect(coverImageExtension(_tinyPngBytes()), 'png');
      expect(
        coverImageExtension(
          Uint8List.fromList(<int>[
            0x52,
            0x49,
            0x46,
            0x46,
            0,
            0,
            0,
            0,
            0x57,
            0x45,
            0x42,
            0x50,
          ]),
        ),
        'webp',
      );
      expect(coverImageExtension(Uint8List.fromList(<int>[1, 2, 3])), isNull);

      Track candidate({
        String title = '晴天',
        String artist = '周杰伦',
        double? duration = 269,
      }) => Track(
        id: 'k:1',
        source: MusicSource.kugou,
        title: title,
        artist: artist,
        ref: 'r',
        duration: duration,
      );
      expect(
        localCoverCandidateMatches(
          title: '晴天',
          artist: '周杰伦',
          duration: const Duration(seconds: 269),
          candidate: candidate(),
        ),
        isTrue,
      );
      expect(
        localCoverCandidateMatches(
          title: '晴天',
          artist: '周杰伦',
          duration: const Duration(seconds: 269),
          candidate: candidate(artist: '别的歌手'),
        ),
        isFalse,
      );
      // 时长差超过 10 秒视为不同版本。
      expect(
        localCoverCandidateMatches(
          title: '晴天',
          artist: '周杰伦',
          duration: const Duration(seconds: 269),
          candidate: candidate(duration: 285),
        ),
        isFalse,
      );
      // 歌手字段包含关系（如合唱/别名）可匹配。
      expect(
        localCoverCandidateMatches(
          title: '晴天',
          artist: '周杰伦',
          duration: null,
          candidate: candidate(artist: '周杰伦 / 方文山'),
        ),
        isTrue,
      );
    });

    test('在线匹配同曲后下载封面并缓存，再查直接复用不重复下载', () async {
      final dir = Directory('${tempDir.path}/covers')..createSync();
      final downloadCalls = <Uri>[];
      final resolver = DefaultLocalCoverResolver(
        catalog: coverCatalog(),
        downloader: (uri) async {
          downloadCalls.add(uri);
          return _tinyJpegBytes();
        },
        coverDirLoader: () async => dir.path,
      );
      final path = await resolver.fetchOnlineCover(
        title: '晴天',
        artist: '周杰伦',
        duration: const Duration(seconds: 269),
      );
      expect(path, isNotEmpty);
      expect(path.endsWith('.jpg'), isTrue);
      expect(File(path).existsSync(), isTrue);
      expect(File(path).readAsBytesSync(), _tinyJpegBytes());
      expect(downloadCalls.single.toString(), 'https://img.test/cover.jpg');

      final again = await resolver.fetchOnlineCover(
        title: '晴天',
        artist: '周杰伦',
        duration: const Duration(seconds: 269),
      );
      expect(again, path);
      expect(downloadCalls.length, 1);
    });

    test('歌手或时长不符、图片无效或未知歌手时不使用错误封面', () async {
      final dir = Directory('${tempDir.path}/covers')..createSync();
      var downloads = 0;
      final wrongArtist = DefaultLocalCoverResolver(
        catalog: coverCatalog(artist: '别的歌手'),
        downloader: (uri) async {
          downloads++;
          return _tinyJpegBytes();
        },
        coverDirLoader: () async => dir.path,
      );
      expect(
        await wrongArtist.fetchOnlineCover(title: '晴天', artist: '周杰伦'),
        '',
      );
      expect(downloads, 0);

      final wrongDuration = DefaultLocalCoverResolver(
        catalog: coverCatalog(duration: 285),
        downloader: (uri) async {
          downloads++;
          return _tinyJpegBytes();
        },
        coverDirLoader: () async => dir.path,
      );
      expect(
        await wrongDuration.fetchOnlineCover(
          title: '晴天',
          artist: '周杰伦',
          duration: const Duration(seconds: 269),
        ),
        '',
      );
      expect(downloads, 0);

      final badImage = DefaultLocalCoverResolver(
        catalog: coverCatalog(),
        downloader: (uri) async {
          downloads++;
          return Uint8List.fromList(<int>[1, 2, 3, 4]);
        },
        coverDirLoader: () async => dir.path,
      );
      expect(await badImage.fetchOnlineCover(title: '晴天', artist: '周杰伦'), '');
      expect(downloads, 1);

      final unknownArtist = DefaultLocalCoverResolver(
        catalog: coverCatalog(artist: '未知歌手'),
        downloader: (uri) async {
          downloads++;
          return _tinyJpegBytes();
        },
        coverDirLoader: () async => dir.path,
      );
      expect(
        await unknownArtist.fetchOnlineCover(title: '晴天', artist: '未知歌手'),
        '',
      );
      expect(downloads, 1);
    });

    Future<
      (ProviderContainer, MemoryKeyValueStore, _FakeRepo, _FakeCoverResolver)
    >
    makeIndexedContainer({
      required List<LocalMusicTrack> tracks,
      bool onlineEnabled = true,
      Map<String, String> localCovers = const <String, String>{},
      String onlineCover = '',
    }) async {
      final store = MemoryKeyValueStore();
      await store.setString(
        kLocalMusicIndexKey,
        jsonEncode(<String, Object?>{
          'version': 2,
          'scannedAt': 123,
          'items': <Object?>[for (final t in tracks) t.toJson()],
        }),
      );
      final resolver = _FakeCoverResolver()
        ..localCovers = Map<String, String>.of(localCovers)
        ..onlineCover = onlineCover;
      final repo = _FakeRepo(initial: tracks);
      final c = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(repo),
          localCoverResolverProvider.overrideWithValue(resolver),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(
              kugou: FakeSourceClient(
                MusicSource.kugou,
                onSearch: (_) async =>
                    const SearchResult(tracks: <Track>[], total: 0),
                onLyric: (_) async => null,
              ),
              qq: FakeSourceClient(
                MusicSource.qq,
                onSearch: (_) async =>
                    const SearchResult(tracks: <Track>[], total: 0),
              ),
              kuwo: FakeSourceClient(
                MusicSource.kuwo,
                onSearch: (_) async =>
                    const SearchResult(tracks: <Track>[], total: 0),
              ),
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      if (!onlineEnabled) {
        c.read(appSettingsProvider.notifier).setLocalOnlineCoverFallback(false);
      }
      await c.read(localMusicControllerProvider.notifier).ensureLoaded();
      return (c, store, repo, resolver);
    }

    test('进入页面时旧索引缺封面曲目先重抽本地、同专辑复用，再在线补齐并写回索引', () async {
      final localFile = File('${tempDir.path}/local.jpg')
        ..writeAsBytesSync(_tinyJpegBytes());
      final onlineFile = File('${tempDir.path}/online.png')
        ..writeAsBytesSync(_tinyPngBytes());
      final t1 = _track(
        'a',
        title: '歌A',
        artist: '歌手A',
        album: '同专辑',
        path: '/music/cover_a.mp3',
      );
      final t2 = _track(
        'b',
        title: '歌B',
        artist: '歌手B',
        album: '另一专辑',
        path: '/music/cover_b.mp3',
      );
      final t3 = _track(
        'c',
        title: '歌C',
        artist: '歌手C',
        album: '同专辑',
        path: '/music/cover_c.mp3',
      );
      final (c, store, _, resolver) = await makeIndexedContainer(
        tracks: <LocalMusicTrack>[t1, t2, t3],
        localCovers: <String, String>{t1.path: localFile.path},
        onlineCover: onlineFile.path,
      );
      await c.read(localMusicControllerProvider.notifier).enterPage();
      await _waitForCover(
        () => c
            .read(localMusicControllerProvider)
            .tracks
            .every((t) => t.coverPath.isNotEmpty),
      );
      final tracks = c.read(localMusicControllerProvider).tracks;
      final byId = <String, LocalMusicTrack>{for (final t in tracks) t.id: t};
      expect(byId['a']!.coverPath, localFile.path);
      expect(byId['c']!.coverPath, localFile.path);
      expect(byId['b']!.coverPath, onlineFile.path);
      expect(resolver.extractCalls.toSet(), <String>{
        t1.path,
        t2.path,
        t3.path,
      });
      expect(resolver.onlineRequests, <String>['歌B|歌手B']);

      final saved = jsonDecode(
        (await store.getString(kLocalMusicIndexKey))!,
      ) as Map<String, dynamic>;
      final savedCovers = <String, String>{
        for (final item in (saved['items'] as List))
          (item as Map<String, dynamic>)['id'] as String:
              (item['coverPath'] ?? '') as String,
      };
      expect(savedCovers['b'], onlineFile.path);
      expect(savedCovers['c'], localFile.path);
    });

    test('关闭在线补封面时不联网搜索，重新打开开关后自动补齐', () async {
      final onlineFile = File('${tempDir.path}/online.jpg')
        ..writeAsBytesSync(_tinyJpegBytes());
      final t1 = _track(
        'a',
        title: '歌A',
        artist: '歌手A',
        album: '专辑A',
        path: '/music/switch_a.mp3',
      );
      final t2 = _track(
        'b',
        title: '歌B',
        artist: '歌手B',
        album: '专辑B',
        path: '/music/switch_b.mp3',
      );
      final (c, _, _, resolver) = await makeIndexedContainer(
        tracks: <LocalMusicTrack>[t1, t2],
        onlineEnabled: false,
        onlineCover: onlineFile.path,
      );
      final controller = c.read(localMusicControllerProvider.notifier);
      await controller.enterPage();
      await _waitForCover(() => resolver.extractCalls.length >= 2);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(resolver.onlineRequests, isEmpty);
      expect(
        c
            .read(localMusicControllerProvider)
            .tracks
            .every((t) => t.coverPath.isEmpty),
        isTrue,
      );

      c.read(appSettingsProvider.notifier).setLocalOnlineCoverFallback(true);
      await _waitForCover(
        () => c
            .read(localMusicControllerProvider)
            .tracks
            .every((t) => t.coverPath == onlineFile.path),
      );
      expect(
        c.read(localMusicControllerProvider).tracks.map((t) => t.coverPath),
        <String>[onlineFile.path, onlineFile.path],
      );
      expect(resolver.onlineRequests.toSet(), <String>{'歌A|歌手A', '歌B|歌手B'});
    });
  });

  group('标签与封面服务（真实文件）', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kesong_tag_test_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('writeTags 真实写回并可回读，备份文件清理干净', () async {
      final file = _writeSampleMp3(tempDir, 'a.mp3', title: 'Old');
      final service = LocalMusicTagService(
        coverDirLoader: () async => '${tempDir.path}/covers',
      );
      await service.writeTags(
        path: file.path,
        title: 'NewTitle',
        artist: 'ArtistA',
        album: 'AlbumB',
      );
      final meta = readMetadata(file, getImage: false);
      expect(meta.title, 'NewTitle');
      expect(meta.artist, 'ArtistA');
      expect(meta.album, 'AlbumB');
      expect(File('${file.path}.kesong_tag_backup').existsSync(), isFalse);
    });

    test('writeTags 对不存在的文件抛 LocalTagException', () async {
      final service = LocalMusicTagService();
      await expectLater(
        service.writeTags(path: '${tempDir.path}/none.mp3', title: 'X'),
        throwsA(isA<LocalTagException>()),
      );
    });

    test('scanTags 抽取内嵌封面落盘并读回内嵌歌词', () async {
      // 构造带 PNG APIC 与 USLT 的文件
      List<int> synchsafe(int n) => <int>[
        (n >> 21) & 0x7f,
        (n >> 14) & 0x7f,
        (n >> 7) & 0x7f,
        n & 0x7f,
      ];
      List<int> frame(String id, List<int> body) => <int>[
        ...id.codeUnits,
        body.length >> 24,
        (body.length >> 16) & 0xff,
        (body.length >> 8) & 0xff,
        body.length & 0xff,
        0,
        0,
        ...body,
      ];

      final frames = <int>[
        ...frame('TIT2', <int>[0, ...'CoverSong'.codeUnits]),
        ...frame('APIC', <int>[
          0,
          ...'image/png'.codeUnits,
          0,
          3,
          0,
          ...List<int>.filled(64, 0x42),
        ]),
        ...frame('USLT', <int>[
          0,
          ...'eng'.codeUnits,
          0,
          ...'[00:00.50]First line\n[00:02.00]Second line'.codeUnits,
        ]),
      ];
      final file = File('${tempDir.path}/cover.mp3');
      final mpegFrame = <int>[
        0xff,
        0xfb,
        0x90,
        0x00,
        ...List<int>.filled(413, 0),
      ];
      file.writeAsBytesSync(<int>[
        ...'ID3'.codeUnits,
        3,
        0,
        0,
        ...synchsafe(frames.length),
        ...frames,
        for (var i = 0; i < 20; i++) ...mpegFrame,
      ], flush: true);

      final coverDir = '${tempDir.path}/covers';
      final service = LocalMusicTagService(
        coverDirLoader: () async => coverDir,
      );
      final result = await service.scanTags(<String>[file.path]);
      final info = result[file.path]!;
      expect(info.title, 'CoverSong');
      expect(info.coverPath, isNotEmpty);
      expect(File(info.coverPath).existsSync(), isTrue);
      expect(File(info.coverPath).lengthSync(), 64);

      final lyric = await service.readLyric(file.path);
      expect(lyric, contains('First line'));
    });
  });

  group('原生仓库层新增能力', () {
    late Directory tempDir;
    late _FakeLocalNative native;
    late _FakeTagService tags;
    late NativeLocalMusicRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kesong_repo_test_');
      native = _FakeLocalNative();
      tags = _FakeTagService();
      repo = NativeLocalMusicRepository(native: native, tagService: tags);
    });

    tearDown(() async {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('扫描后为曲目补齐封面路径', () async {
      final f = _writeSampleMp3(tempDir, 'song.mp3');
      native.rows = <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'a:1',
          'path': f.path,
          'fileName': 'song.mp3',
          'title': 'Old',
          'artist': 'A',
          'durationMs': 60000,
          'size': f.lengthSync(),
          'modifiedAt': 1000,
          'ext': 'mp3',
        },
      ];
      tags.tagsToReturn = <String, LocalTagInfo>{
        f.path: LocalTagInfo(
          title: 'TagTitle',
          artist: 'TagArtist',
          coverPath: '${tempDir.path}/cover.jpg',
        ),
      };
      final outcome = await repo.scan();
      expect(outcome.status, LocalMusicScanStatus.ok);
      final track = outcome.tracks.single;
      expect(track.coverPath, '${tempDir.path}/cover.jpg');
      expect(track.title, 'TagTitle');
      expect(tags.scanTagsCalls, 1);
    });

    test('系统资料库曲目模型序列化、封面字段与 isSystemLibrary 标记', () async {
      // defaultTargetPlatform 在测试环境是 android/linux，非 iOS 不会请求库，直接测模型行为。
      const sysTrackPath = 'ipod-library://item/item.99';
      final t = _track(
        'sys:99',
        title: 'LibrarySong',
        path: sysTrackPath,
        coverPath: '/cover/99.jpg',
      );
      expect(t.isSystemLibrary, isTrue);
      final track = t.toTrack();
      expect(track.data['localCoverPath'], '/cover/99.jpg');
      final restored = LocalMusicTrack.fromJson(t.toJson())!;
      expect(restored.coverPath, '/cover/99.jpg');
      expect(restored.isSystemLibrary, isTrue);
    });

    test('updateTags 无写权限时抛错且不写标签；系统库曲目拒绝改标签', () async {
      final f = _writeSampleMp3(tempDir, 'tag.mp3');
      final local = _track('a:1', path: f.path);
      native.writePermission = false;
      await expectLater(
        repo.updateTags(local, title: 'New'),
        throwsA(isA<LocalMusicException>()),
      );
      expect(tags.writeCalls, isEmpty);

      native.writePermission = true;
      await repo.updateTags(local, title: 'New', artist: 'Singer');
      expect(tags.writeCalls, <String>[f.path]);
      expect(native.writePermissionRequests, isNotEmpty);

      final sys = _track('sys:1', path: 'ipod-library://item/item.1');
      await expectLater(
        repo.updateTags(sys, title: 'Nope'),
        throwsA(isA<LocalMusicException>()),
      );
    });

    test('renameFile 清洗文件名与扩展名，拒绝系统库曲目', () async {
      native.renameResult = <String, dynamic>{
        'id': 'a:9',
        'path': '/fake/music/NewName.mp3',
        'fileName': 'NewName.mp3',
      };
      final track = _track('a:1', path: '/fake/music/Old.mp3');
      final renamed = await repo.renameFile(track, 'NewName.mp3');
      expect(native.renamedNames, <String>['NewName.mp3']);
      expect(renamed.path, '/fake/music/NewName.mp3');
      expect(renamed.id, 'a:9');

      expect(sanitizeFileBaseName('a/b:c.mp3'), 'abc');
      expect(sanitizeFileBaseName('..'), '');
      await expectLater(
        repo.renameFile(_track('s', path: 'ipod-library://a'), 'x'),
        throwsA(isA<LocalMusicException>()),
      );
    });

    test('deleteFile 删除普通文件并拒绝删除系统库曲目', () async {
      final ok = await repo.deleteFile(_track('a:1'));
      expect(ok, isTrue);
      expect(native.deletedNativePaths, <String>[_track('a:1').path]);
      await expectLater(
        repo.deleteFile(_track('s', path: 'ipod-library://item/2')),
        throwsA(isA<LocalMusicException>()),
      );
    });

    test('renameFile 保留已缓存封面，deleteFile 不直接删可能共用的封面', () async {
      final cover = File('${tempDir.path}/shared.jpg')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final track = _track(
        'a:1',
        path: '/fake/music/Old.mp3',
        coverPath: cover.path,
      );
      native.renameResult = <String, dynamic>{
        'id': 'a:9',
        'path': '/fake/music/NewName.mp3',
        'fileName': 'NewName.mp3',
      };
      final renamed = await repo.renameFile(track, 'NewName');
      expect(renamed.coverPath, cover.path);
      expect(cover.existsSync(), isTrue);

      await repo.deleteFile(renamed);
      expect(cover.existsSync(), isTrue);
    });
  });

  group('播放器本地分支扩展', () {
    late Directory tempDir;
    late FakePlayerEngine engine;
    late PlaybackClock clock;
    late ProviderContainer container;

    Future<void> buildContainer({
      Future<String?> Function(String)? lyricReader,
    }) async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      engine = FakePlayerEngine();
      clock = PlaybackClock(nowMicros: () => 0);
      container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          playbackClockProvider.overrideWithValue(clock),
          playbackRetryDelayProvider.overrideWithValue(Duration.zero),
          playerEngineProvider.overrideWithValue(engine),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(
              kugou: FakeKugouClient(),
              qq: FakeSourceClient(MusicSource.qq),
              kuwo: FakeSourceClient(MusicSource.kuwo),
            ),
          ),
          localCoverResolverProvider.overrideWithValue(_FakeCoverResolver()),
          if (lyricReader != null)
            localLyricReaderProvider.overrideWithValue(lyricReader),
        ],
      );
      container.read(playerControllerProvider);
      await _flush();
    }

    tearDown(() async {
      try {
        container.dispose();
      } catch (_) {}
      try {
        clock.dispose();
      } catch (_) {}
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('内嵌歌词解析后进入歌词舞台并传本地封面给引擎', () async {
      await buildContainer(
        lyricReader: (_) async => '[00:00.50]第一句\n[00:02.00]第二句',
      );
      final file = File('${tempDir.path}/with_lyric.mp3')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final track = Track(
        id: 'local:t1',
        source: MusicSource.local,
        title: '本地歌',
        artist: '歌手',
        ref: file.path,
        data: <String, dynamic>{
          'localPath': file.path,
          'localCoverPath': '/cover/local.jpg',
        },
      );
      await container.read(playerControllerProvider.notifier).playTrack(track);
      await _flush();
      final state = container.read(playerControllerProvider);
      expect(state.status, PlaybackStatus.playing);
      expect(state.lyricStatus, LyricLoadStatus.ready);
      expect(state.lyric.lines.length, 2);
      expect(engine.loads.single.cover, '/cover/local.jpg');
    });

    test('系统音乐资料库 ipod-library:// 曲目不要求本地文件存在，直接交给引擎', () async {
      var lyricCalled = false;
      await buildContainer(
        lyricReader: (_) async {
          lyricCalled = true;
          return null;
        },
      );
      const url = 'ipod-library://item/item.12345';
      final track = Track(
        id: 'local:sys',
        source: MusicSource.local,
        title: '资料库歌曲',
        artist: 'Apple',
        ref: url,
        data: const <String, dynamic>{'localPath': url},
      );
      await container.read(playerControllerProvider.notifier).playTrack(track);
      await _flush();
      final state = container.read(playerControllerProvider);
      expect(state.status, PlaybackStatus.playing);
      expect(state.lyricStatus, LyricLoadStatus.empty);
      expect(engine.loads.single.url, url);
      expect(lyricCalled, isFalse);
    });

    test('系统音乐资料库曲目读到 MPMediaItem 歌词后进入歌词舞台', () async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      var libraryPath = '';
      final libClock = PlaybackClock(nowMicros: () => 0);
      final libEngine = FakePlayerEngine();
      final c = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          playbackClockProvider.overrideWithValue(libClock),
          playbackRetryDelayProvider.overrideWithValue(Duration.zero),
          playerEngineProvider.overrideWithValue(libEngine),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(
              kugou: FakeKugouClient(),
              qq: FakeSourceClient(MusicSource.qq),
              kuwo: FakeSourceClient(MusicSource.kuwo),
            ),
          ),
          localLibraryLyricReaderProvider.overrideWithValue((path) async {
            libraryPath = path;
            return '[00:01.00]资料库同步歌词';
          }),
          localCoverResolverProvider.overrideWithValue(_FakeCoverResolver()),
        ],
      );
      addTearDown(() {
        c.dispose();
        libClock.dispose();
      });
      c.read(playerControllerProvider);
      await _flush();
      const url = 'ipod-library://item/item.mp3?id=8899';
      final track = Track(
        id: 'local:sys2',
        source: MusicSource.local,
        title: '资料库有歌词',
        artist: 'Apple',
        ref: url,
        data: const <String, dynamic>{'localPath': url},
      );
      await c.read(playerControllerProvider.notifier).playTrack(track);
      await _flush();
      expect(libraryPath, url);
      final state = c.read(playerControllerProvider);
      expect(state.lyricStatus, LyricLoadStatus.ready);
      expect(state.lyric.lines.single.text, '资料库同步歌词');
    });

    Future<ProviderContainer> buildFallbackContainer({
      required FakeSourceClient qq,
      bool enableSettings = true,
      String? Function(String)? localReader,
    }) async {
      final cClock = PlaybackClock(nowMicros: () => 0);
      final cEngine = FakePlayerEngine();
      final c = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          playbackClockProvider.overrideWithValue(cClock),
          playbackRetryDelayProvider.overrideWithValue(Duration.zero),
          playerEngineProvider.overrideWithValue(cEngine),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(
              kugou: FakeSourceClient(
                MusicSource.kugou,
                onLyric: (_) async => null,
              ),
              qq: qq,
              kuwo: FakeSourceClient(
                MusicSource.kuwo,
                onLyric: (_) async => null,
              ),
            ),
          ),
          localLyricReaderProvider.overrideWithValue(
            (path) async => localReader?.call(path),
          ),
          localCoverResolverProvider.overrideWithValue(_FakeCoverResolver()),
        ],
      );
      addTearDown(() {
        c.dispose();
        cClock.dispose();
      });
      if (!enableSettings) {
        c.read(appSettingsProvider.notifier).setLocalOnlineLyricFallback(false);
      }
      c.read(playerControllerProvider);
      await _flush();
      return c;
    }

    Track localTrack(
      Directory dir, {
      String title = '晴天',
      String artist = '周杰伦',
    }) {
      final file = File('${dir.path}/$title.mp3')..writeAsBytesSync(<int>[1]);
      return Track(
        id: 'local:$title',
        source: MusicSource.local,
        title: title,
        artist: artist,
        ref: file.path,
        duration: 269,
        data: <String, dynamic>{'localPath': file.path},
      );
    }

    test('本地无内嵌歌词且开关开启时按歌名歌手在线匹配歌词', () async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      var searched = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearch: (keyword) async {
          searched++;
          return SearchResult(
            tracks: <Track>[
              Track(
                id: 'qq:1',
                source: MusicSource.qq,
                title: '晴天',
                artist: '周杰伦',
                ref: 'qq1',
                duration: 270,
              ),
            ],
            total: 1,
          );
        },
        onLyric: (track) async =>
            const LyricFetch(raw: '[00:01.00]在线补的歌词', format: 'lrc'),
      );
      final c = await buildFallbackContainer(qq: qq);
      await c
          .read(playerControllerProvider.notifier)
          .playTrack(localTrack(tempDir));
      await _flush();
      final state = c.read(playerControllerProvider);
      expect(searched, 1);
      expect(state.lyricStatus, LyricLoadStatus.ready);
      expect(state.lyric.lines.single.text, '在线补的歌词');
    });

    test('本地内嵌歌词优先，不触发在线搜索', () async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      var searched = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearch: (_) async {
          searched++;
          return const SearchResult(tracks: <Track>[], total: 0);
        },
      );
      final c = await buildFallbackContainer(
        qq: qq,
        localReader: (_) => '[00:01.00]内嵌已有',
      );
      await c
          .read(playerControllerProvider.notifier)
          .playTrack(localTrack(tempDir));
      await _flush();
      expect(searched, 0);
      expect(c.read(playerControllerProvider).lyric.lines.single.text, '内嵌已有');
    });

    test('关闭本地在线补歌词开关后不发起在线搜索并保持空歌词', () async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      var searched = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearch: (_) async {
          searched++;
          return const SearchResult(tracks: <Track>[], total: 0);
        },
      );
      final c = await buildFallbackContainer(qq: qq, enableSettings: false);
      await c
          .read(playerControllerProvider.notifier)
          .playTrack(localTrack(tempDir));
      await _flush();
      expect(searched, 0);
      expect(
        c.read(playerControllerProvider).lyricStatus,
        LyricLoadStatus.empty,
      );
    });

    test('在线歌词搜索异常时静默回退空歌词，不影响本地播放', () async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearch: (_) async => throw StateError('network down'),
      );
      final c = await buildFallbackContainer(qq: qq);
      await c
          .read(playerControllerProvider.notifier)
          .playTrack(localTrack(tempDir));
      await _flush();
      final state = c.read(playerControllerProvider);
      expect(state.status, PlaybackStatus.playing);
      expect(state.lyricStatus, LyricLoadStatus.empty);
    });

    test('在线匹配不到同一首（歌手不符）时不使用别的歌歌词', () async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[
            Track(
              id: 'qq:other',
              source: MusicSource.qq,
              title: '晴天',
              artist: '别的歌手',
              ref: 'x',
              duration: 270,
            ),
          ],
          total: 1,
        ),
      );
      final c = await buildFallbackContainer(qq: qq);
      await c
          .read(playerControllerProvider.notifier)
          .playTrack(localTrack(tempDir));
      await _flush();
      expect(
        c.read(playerControllerProvider).lyricStatus,
        LyricLoadStatus.empty,
      );
    });

    Future<ProviderContainer> buildCoverPlayable({
      required _FakeCoverResolver resolver,
      required Directory dir,
      bool onlineEnabled = true,
    }) async {
      final cClock = PlaybackClock(nowMicros: () => 0);
      final cEngine = FakePlayerEngine();
      final c = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          playbackClockProvider.overrideWithValue(cClock),
          playbackRetryDelayProvider.overrideWithValue(Duration.zero),
          playerEngineProvider.overrideWithValue(cEngine),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(
              kugou: FakeSourceClient(
                MusicSource.kugou,
                onSearch: (_) async =>
                    const SearchResult(tracks: <Track>[], total: 0),
                onLyric: (_) async => null,
              ),
              qq: FakeSourceClient(
                MusicSource.qq,
                onSearch: (_) async =>
                    const SearchResult(tracks: <Track>[], total: 0),
              ),
              kuwo: FakeSourceClient(
                MusicSource.kuwo,
                onSearch: (_) async =>
                    const SearchResult(tracks: <Track>[], total: 0),
              ),
            ),
          ),
          localLyricReaderProvider.overrideWithValue((_) async => null),
          localCoverResolverProvider.overrideWithValue(resolver),
        ],
      );
      addTearDown(() {
        c.dispose();
        cClock.dispose();
      });
      if (!onlineEnabled) {
        c.read(appSettingsProvider.notifier).setLocalOnlineCoverFallback(false);
      }
      c.read(playerControllerProvider);
      await _flush();
      return c;
    }

    test('本地起播缺封面时后台在线补齐并更新当前曲目封面', () async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      final coverFile = File('${tempDir.path}/cover.jpg')
        ..writeAsBytesSync(_tinyJpegBytes());
      final resolver = _FakeCoverResolver()..onlineCover = coverFile.path;
      final c = await buildCoverPlayable(resolver: resolver, dir: tempDir);
      final file = File('${tempDir.path}/song.mp3')..writeAsBytesSync(<int>[1]);
      final track = Track(
        id: 'local:cover1',
        source: MusicSource.local,
        title: '缺封面',
        artist: '某歌手',
        ref: file.path,
        duration: 200,
        data: <String, dynamic>{'localPath': file.path},
      );
      await c.read(playerControllerProvider.notifier).playTrack(track);
      await _waitForCover(
        () =>
            c.read(playerControllerProvider).track?.data['localCoverPath'] ==
            coverFile.path,
      );
      final state = c.read(playerControllerProvider);
      expect(resolver.onlineRequests, contains('缺封面|某歌手'));
      expect(state.track!.data['localCoverPath'], coverFile.path);
      expect(state.status, PlaybackStatus.playing);
    });

    test('关闭在线补封面时本地起播不请求在线封面', () async {
      tempDir = await Directory.systemTemp.createTemp('kesong_play_ext_');
      final coverFile = File('${tempDir.path}/cover.jpg')
        ..writeAsBytesSync(_tinyJpegBytes());
      final resolver = _FakeCoverResolver()..onlineCover = coverFile.path;
      final c = await buildCoverPlayable(
        resolver: resolver,
        dir: tempDir,
        onlineEnabled: false,
      );
      final file = File('${tempDir.path}/song.mp3')..writeAsBytesSync(<int>[1]);
      final track = Track(
        id: 'local:cover2',
        source: MusicSource.local,
        title: '缺封面',
        artist: '某歌手',
        ref: file.path,
        duration: 200,
        data: <String, dynamic>{'localPath': file.path},
      );
      await c.read(playerControllerProvider.notifier).playTrack(track);
      await _flush();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(resolver.onlineRequests, isEmpty);
      expect(
        c.read(playerControllerProvider).track!.data['localCoverPath'],
        isNull,
      );
    });
  });

  group('控制器与本地歌单联动', () {
    late MemoryKeyValueStore store;

    Future<ProviderContainer> makeContainer(
      _FakeRepo repo, {
      List<Override> extra = const <Override>[],
    }) async {
      store = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(repo),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(
              kugou: FakeKugouClient(),
              qq: FakeSourceClient(MusicSource.qq),
              kuwo: FakeSourceClient(MusicSource.kuwo),
            ),
          ),
          ...extra,
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(localMusicControllerProvider.notifier)
          .ensureLoaded();
      await container
          .read(localPlaylistsControllerProvider.notifier)
          .ensureLoaded();
      return container;
    }

    test('重命名同步索引与本地歌单引用', () async {
      final a = _track('a:1', path: '/music/a.mp3');
      final b = _track('a:2', title: '稻香', path: '/music/b.mp3');
      final repo = _FakeRepo(initial: <LocalMusicTrack>[a, b]);
      final container = await makeContainer(repo);
      final controller = container.read(localMusicControllerProvider.notifier);
      await controller.scan();
      final playlist = await container
          .read(localPlaylistsControllerProvider.notifier)
          .createPlaylist('我爱听');
      await container.read(localPlaylistsControllerProvider.notifier).addTracks(
        playlist!.id,
        <LocalMusicTrack>[a, b],
      );

      final renamed = await controller.renameTrack(a, '新晴天');
      expect(renamed, isNotNull);
      expect(renamed!.path, '/music/新晴天.mp3');
      final state = container.read(localMusicControllerProvider);
      expect(state.tracks.any((t) => t.path == renamed.path), isTrue);
      expect(state.tracks.any((t) => t.path == '/music/a.mp3'), isFalse);

      final updatedPlaylist = container
          .read(localPlaylistsControllerProvider)
          .byId(playlist.id)!;
      expect(updatedPlaylist.paths, contains('/music/新晴天.mp3'));
      expect(updatedPlaylist.paths, isNot(contains('/music/a.mp3')));
    });

    test('删除曲目同步清理索引、歌单引用与播放器队列', () async {
      final a = _track('a:1', title: '歌曲A', path: '/music/a.mp3');
      final b = _track('a:2', title: '歌曲B', path: '/music/b.mp3');
      final repo = _FakeRepo(initial: <LocalMusicTrack>[a, b]);
      final container = await makeContainer(repo);
      final controller = container.read(localMusicControllerProvider.notifier);
      await controller.scan();
      final playlists = container.read(
        localPlaylistsControllerProvider.notifier,
      );
      final playlist = await playlists.createPlaylist('临时');
      await playlists.addTracks(playlist!.id, <LocalMusicTrack>[a, b]);

      final player = container.read(playerControllerProvider.notifier);
      await player.playTrack(
        a.toTrack(),
        queue: <Track>[a.toTrack(), b.toTrack()],
        index: 0,
      );
      await _flush();
      expect(container.read(playerControllerProvider).queue.length, 2);

      // 删除 b（队列里不是当前播放的）
      final deleted = await controller.deleteTracks(<LocalMusicTrack>[b]);
      expect(deleted, <String>{b.path});
      expect(container.read(localMusicControllerProvider).tracks.length, 1);
      expect(
        container
            .read(localPlaylistsControllerProvider)
            .byId(playlist.id)!
            .paths,
        <String>[a.path],
      );
      expect(
        container
            .read(playerControllerProvider)
            .queue
            .map((t) => t.id)
            .contains(b.toTrack().id),
        isFalse,
      );
    });

    test('删除共用封面的曲目时只删掉没有任何曲目引用的封面文件', () async {
      final dir = await Directory.systemTemp.createTemp('kesong_cover_ref_');
      addTearDown(() async {
        if (dir.existsSync()) await dir.delete(recursive: true);
      });
      final shared = File('${dir.path}/shared.jpg')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final solo = File('${dir.path}/solo.jpg')
        ..writeAsBytesSync(<int>[4, 5, 6]);
      final a = _track(
        'a:1',
        title: '同专辑A',
        album: '共用专辑',
        path: '/music/a.mp3',
        coverPath: shared.path,
      );
      final b = _track(
        'a:2',
        title: '同专辑B',
        album: '共用专辑',
        path: '/music/b.mp3',
        coverPath: shared.path,
      );
      final c = _track(
        'a:3',
        title: '独享封面',
        album: '另一张',
        path: '/music/c.mp3',
        coverPath: solo.path,
      );
      final repo = _FakeRepo(initial: <LocalMusicTrack>[a, b, c]);
      final container = await makeContainer(repo);
      final controller = container.read(localMusicControllerProvider.notifier);
      await controller.scan();

      await controller.deleteTracks(<LocalMusicTrack>[a]);
      expect(shared.existsSync(), isTrue);

      await controller.deleteTracks(<LocalMusicTrack>[c]);
      expect(solo.existsSync(), isFalse);

      await controller.deleteTracks(<LocalMusicTrack>[b]);
      expect(shared.existsSync(), isFalse);
    });

    test('改标签失败时保留原曲目并给出错误文案', () async {
      final a = _track('a:1');
      final repo = _FakeRepo(initial: <LocalMusicTrack>[a])
        ..updateTagsError = const LocalMusicException('权限被拒');
      final container = await makeContainer(repo);
      final controller = container.read(localMusicControllerProvider.notifier);
      await controller.scan();
      final result = await controller.updateTags(a, title: '新名字');
      expect(result, isNull);
      expect(
        container.read(localMusicControllerProvider).tracks.single.title,
        '晴天',
      );
      expect(container.read(localMusicControllerProvider).error, '权限被拒');
    });

    test('本地歌单 CRUD、去重、持久化恢复与顺序解析', () async {
      final a = _track('a:1', path: '/music/a.mp3');
      final b = _track('a:2', path: '/music/b.mp3');
      final repo = _FakeRepo();
      final container = await makeContainer(repo);
      final c = container.read(localPlaylistsControllerProvider.notifier);
      expect(await c.createPlaylist('   '), isNull);
      final p = await c.createPlaylist('通勤');
      expect(p, isNotNull);
      expect(await c.addTracks(p!.id, <LocalMusicTrack>[a, b]), 2);
      expect(await c.addTracks(p.id, <LocalMusicTrack>[a]), 0);
      expect(await c.renamePlaylist(p.id, '晚间'), isTrue);

      final resolved = resolveLocalPlaylistTracks(
        c.state.byId(p.id)!,
        <LocalMusicTrack>[b],
      );
      expect(resolved.map((t) => t.path), <String>[b.path]);

      // 用同一个 store 新建容器验证恢复
      final container2 = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container2.dispose);
      final sub = container2.listen(
        localPlaylistsControllerProvider,
        (_, _) {},
      );
      addTearDown(sub.close);
      await container2
          .read(localPlaylistsControllerProvider.notifier)
          .ensureLoaded();
      final restored = container2
          .read(localPlaylistsControllerProvider)
          .byId(p.id)!;
      expect(restored.name, '晚间');
      expect(restored.paths.length, 2);

      expect(await c.deletePlaylist(p.id), isTrue);
      expect(c.state.byId(p.id), isNull);
    });
  });

  group('界面：歌单、更多菜单、全局搜索', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kesong_lm_ui_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    Future<void> pumpWithRouter(
      WidgetTester tester, {
      required _FakeRepo repo,
      Size size = const Size(390, 844),
      Map<String, LocalMusicTrack> initialTracks =
          const <String, LocalMusicTrack>{},
      MemoryKeyValueStore? store,
      bool seedIndex = true,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final keyStore = store ?? MemoryKeyValueStore();
      final tracks = initialTracks.values.toList(growable: false);
      if (seedIndex) {
        await keyStore.setString(
          'kesong.localMusic.v1',
          '{"version":1,"scannedAt":1700000000000,"items":['
              '${tracks.map((t) => _jsonOf(t)).join(',')}'
              ']}',
        );
      }
      final router = GoRouter(
        initialLocation: '/local-music',
        routes: <RouteBase>[
          GoRoute(
            path: '/local-music',
            builder: (context, state) => const LocalMusicPage(),
          ),
          GoRoute(
            path: '/local-music/playlist/:id',
            builder: (context, state) => LocalPlaylistDetailPage(
              playlistId: state.pathParameters['id']!,
            ),
          ),
          GoRoute(
            path: '/player',
            builder: (context, state) => Scaffold(
              key: const Key('fake-player-page'),
              body: const Text('PLAYER'),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(keyStore),
            localMusicRepositoryProvider.overrideWithValue(repo),
            cacheNativeProvider.overrideWithValue(FakeCacheNative()),
            playerEngineProvider.overrideWithValue(FakePlayerEngine()),
            musicCatalogProvider.overrideWithValue(
              buildTestCatalog(
                kugou: FakeKugouClient(),
                qq: FakeSourceClient(MusicSource.qq),
                kuwo: FakeSourceClient(MusicSource.kuwo),
              ),
            ),
          ],
          child: MaterialApp.router(
            theme: buildKesongTheme(Brightness.light),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('本地音乐页切到歌单页签、新建歌单并点进详情页', (tester) async {
      await pumpWithRouter(
        tester,
        repo: _FakeRepo(initial: <LocalMusicTrack>[_track('a:1')]),
        initialTracks: <String, LocalMusicTrack>{'a:1': _track('a:1')},
      );
      // 预置已扫描过避免首次自动扫描
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-playlists')),
      );
      await tester.pumpAndSettle();
      expect(find.text('还没有本地歌单'), findsOneWidget);

      // 新建按钮胶囊要容纳图标 + 四个字，不能被压成「+ 新…」。
      final createButton = find.byKey(
        const ValueKey<String>('local-playlist-create'),
      );
      expect(tester.getSize(createButton).width, greaterThanOrEqualTo(128));

      await tester.tap(createButton);
      await tester.pumpAndSettle();
      // 弹窗保持至少 280 的合理宽度，输入框不被压窄。
      expect(
        tester.getSize(find.byType(AlertDialog)).width,
        greaterThanOrEqualTo(280),
      );
      expect(
        tester
            .getSize(find.byKey(const Key('local-playlist-dialog-input')))
            .width,
        greaterThanOrEqualTo(200),
      );
      await tester.enterText(
        find.byKey(const Key('local-playlist-dialog-input')),
        '睡前',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('local-playlist-dialog-confirm')));
      await tester.pumpAndSettle();

      expect(find.text('睡前'), findsOneWidget);
      expect(find.text('0 首'), findsOneWidget);

      expect(tester.takeException(), isNull);
      await tester.tap(find.text('睡前'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-playlist-detail-list')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('歌单详情页播放全部、移除歌曲与添加歌曲弹窗', (tester) async {
      final a = _track('a:1', title: '第一首', path: '${tempDir.path}/a.mp3');
      File(a.path).writeAsBytesSync(<int>[1, 2, 3]);
      final b = _track('a:2', title: '第二首', path: '${tempDir.path}/b.mp3');
      File(b.path).writeAsBytesSync(<int>[1, 2, 3]);
      await pumpWithRouter(
        tester,
        repo: _FakeRepo(initial: <LocalMusicTrack>[a, b]),
        initialTracks: <String, LocalMusicTrack>{'a:1': a, 'a:2': b},
      );
      // 先在控制器里建歌单
      final context = tester.element(find.byType(LocalMusicPage));
      final container = ProviderScope.containerOf(context);
      final c = container.read(localPlaylistsControllerProvider.notifier);
      final p = await c.createPlaylist('我的歌单');
      await c.addTracks(p!.id, <LocalMusicTrack>[a, b]);
      await tester.pumpAndSettle();

      final router = GoRouter.of(context);
      router.go('/local-music/playlist/${p.id}');
      await tester.pumpAndSettle();

      expect(find.text('第一首'), findsOneWidget);
      expect(find.text('第二首'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final removeKey = find.byKey(
        ValueKey<String>('local-playlist-remove-${a.id}'),
      );
      expect(removeKey, findsOneWidget);
      await tester.ensureVisible(removeKey);
      await tester.pumpAndSettle();
      await tester.tap(removeKey);
      await tester.pumpAndSettle();
      expect(c.state.byId(p.id)!.count, 1);

      // 添加歌曲弹窗把第二首加回来（第一首已在列表外）
      await tester.tap(find.byKey(const Key('local-playlist-add-songs')));
      await tester.pumpAndSettle();
      final candidate = find.byKey(
        ValueKey<String>('local-playlist-candidate-${a.id}'),
      );
      expect(candidate, findsOneWidget);
      await tester.tap(candidate);
      await tester.pump();
      await tester.tap(find.byKey(const Key('local-playlist-add-confirm')));
      await tester.pumpAndSettle();
      expect(c.state.byId(p.id)!.count, 2);
    });

    testWidgets('歌单详情横屏与本地音乐页歌单页签横屏不溢出', (tester) async {
      final a = _track('a:1', title: '横屏歌曲', path: '/fake/music/a.mp3');
      await pumpWithRouter(
        tester,
        repo: _FakeRepo(initial: <LocalMusicTrack>[a]),
        size: const Size(844, 390),
        initialTracks: <String, LocalMusicTrack>{'a:1': a},
      );
      final context = tester.element(find.byType(LocalMusicPage));
      final container = ProviderScope.containerOf(context);
      final c = container.read(localPlaylistsControllerProvider.notifier);
      final p = await c.createPlaylist('横屏歌单');
      await c.addTracks(p!.id, <LocalMusicTrack>[a]);

      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-playlists')),
      );
      await tester.pumpAndSettle();
      expect(find.text('横屏歌单'), findsOneWidget);
      expect(tester.takeException(), isNull);

      GoRouter.of(context).push('/local-music/playlist/${p.id}');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-playlist-detail-list')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('更多菜单对本地曲目展示本地管理项并支持编辑标签', (tester) async {
      final a = _track('a:1', path: '/fake/music/tags.mp3');
      await pumpWithRouter(
        tester,
        repo: _FakeRepo(initial: <LocalMusicTrack>[a]),
        initialTracks: <String, LocalMusicTrack>{'a:1': a},
      );
      final track = a.toTrack();
      final context = tester.element(find.byType(LocalMusicPage));
      showTrackActionsSheet(context, track);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('local-action-add-playlist')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('local-action-edit-tags')), findsOneWidget);
      expect(find.byKey(const Key('local-action-rename-file')), findsOneWidget);
      expect(find.byKey(const Key('local-action-delete-file')), findsOneWidget);

      await tester.tap(find.byKey(const Key('local-action-edit-tags')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('local-tags-title')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('local-tags-title')), '改名后');
      await tester.pump();
      await tester.tap(find.byKey(const Key('local-tags-confirm')));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(context);
      expect(
        container.read(localMusicControllerProvider).tracks.single.title,
        '改名后',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('本地歌单加入弹层：从曲目更多菜单新建歌单并加入', (tester) async {
      final a = _track('a:1', path: '/fake/music/p.mp3');
      await pumpWithRouter(
        tester,
        repo: _FakeRepo(initial: <LocalMusicTrack>[a]),
        initialTracks: <String, LocalMusicTrack>{'a:1': a},
      );
      final context = tester.element(find.byType(LocalMusicPage));
      showTrackActionsSheet(context, a.toTrack());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('local-action-add-playlist')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('local-playlist-pick-create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('local-playlist-dialog-input')),
        '单曲循环',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('local-playlist-dialog-confirm')));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(context);
      final playlists = container
          .read(localPlaylistsControllerProvider)
          .playlists;
      expect(playlists.single.name, '单曲循环');
      expect(playlists.single.paths, <String>[a.path]);
    });

    testWidgets('LocalSearchSection：未扫描整块隐藏，扫描后有匹配才展示', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      Widget wrap(MemoryKeyValueStore keyStore, _FakeRepo repo) {
        return ProviderScope(
          key: UniqueKey(),
          overrides: [
            keyValueStoreProvider.overrideWithValue(keyStore),
            localMusicRepositoryProvider.overrideWithValue(repo),
            cacheNativeProvider.overrideWithValue(FakeCacheNative()),
            playerEngineProvider.overrideWithValue(FakePlayerEngine()),
            musicCatalogProvider.overrideWithValue(
              buildTestCatalog(
                kugou: FakeKugouClient(),
                qq: FakeSourceClient(MusicSource.qq),
                kuwo: FakeSourceClient(MusicSource.kuwo),
              ),
            ),
          ],
          child: MaterialApp(
            theme: buildKesongTheme(Brightness.light),
            home: const Scaffold(body: LocalSearchSection(query: '晴天')),
          ),
        );
      }

      // 1) 未扫描：分组与旧扫描提示都不再出现
      final repo = _FakeRepo(
        initial: <LocalMusicTrack>[_track('a:1', title: '本地晴天')],
      );
      await tester.pumpWidget(wrap(MemoryKeyValueStore(), repo));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-search-section')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('local-search-scan-prompt')),
        findsNothing,
      );
      expect(repo.scanCalls, 0);

      // 2) 已扫描且有曲库：有匹配才展示分组
      final scanned = MemoryKeyValueStore();
      await scanned.setString(
        'kesong.localMusic.v1',
        '{"version":1,"scannedAt":1700000000000,"items":[${_jsonOf(_track('a:1', title: '本地晴天'))}]}',
      );
      await tester.pumpWidget(wrap(scanned, _FakeRepo()));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-search-section')),
        findsOneWidget,
      );
      expect(find.text('本地晴天'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('LocalSearchHint：未扫描时在空态给一行提示，点击进入本地音乐页', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final router = GoRouter(
        initialLocation: '/search',
        routes: <RouteBase>[
          GoRoute(
            path: '/search',
            builder: (context, state) =>
                const Scaffold(body: Column(children: [LocalSearchHint()])),
          ),
          GoRoute(
            path: '/local-music',
            builder: (context, state) =>
                const Scaffold(body: Text('LOCAL PAGE')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
            localMusicRepositoryProvider.overrideWithValue(_FakeRepo()),
            cacheNativeProvider.overrideWithValue(FakeCacheNative()),
            playerEngineProvider.overrideWithValue(FakePlayerEngine()),
            musicCatalogProvider.overrideWithValue(
              buildTestCatalog(
                kugou: FakeKugouClient(),
                qq: FakeSourceClient(MusicSource.qq),
                kuwo: FakeSourceClient(MusicSource.kuwo),
              ),
            ),
          ],
          child: MaterialApp.router(
            theme: buildKesongTheme(Brightness.light),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-search-hint')),
        findsOneWidget,
      );
      expect(find.text('想听手机里的歌？'), findsOneWidget);
      expect(find.text('扫描本地音乐 ›'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('local-search-hint')));
      await tester.pumpAndSettle();
      expect(find.text('LOCAL PAGE'), findsOneWidget);
    });

    testWidgets('iOS 未连接资料库：进页不自动授权，点连接后授权并扫描', (tester) async {
      final repo = _FakeRepo()
        ..supportsImportValue = true
        ..supportsSystemLibraryValue = true
        ..libraryAuthValue = LocalLibraryAuthStatus.notDetermined
        ..requestLibraryAuthValue = LocalLibraryAuthStatus.authorized
        ..scanResult = LocalMusicScanOutcome(
          status: LocalMusicScanStatus.ok,
          tracks: <LocalMusicTrack>[_track('ios:1', title: '资料库晴天')],
        );
      await pumpWithRouter(tester, repo: repo, seedIndex: false);

      expect(repo.scanCalls, 0);
      expect(
        find.byKey(const ValueKey<String>('local-music-library-gate')),
        findsOneWidget,
      );
      expect(find.text('连接 Apple Music 资料库'), findsWidgets);
      expect(
        find.byKey(const ValueKey<String>('local-music-import-files')),
        findsOneWidget,
      );
      // 未连接时不显示分段与搜索框
      expect(
        find.byKey(const ValueKey<String>('local-music-search')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-connect-library')),
      );
      await tester.pumpAndSettle();
      expect(repo.scanCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('local-music-library-pill')),
        findsOneWidget,
      );
      expect(find.text('资料库晴天'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('iOS 已拒绝资料库：展示去系统设置，不重复弹授权', (tester) async {
      final repo = _FakeRepo()
        ..supportsSystemLibraryValue = true
        ..libraryAuthValue = LocalLibraryAuthStatus.denied;
      await pumpWithRouter(tester, repo: repo, seedIndex: false);

      expect(repo.scanCalls, 0);
      expect(find.text('还没拿到资料库权限'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('local-music-connect-library')),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-library-settings')),
      );
      await tester.pumpAndSettle();
      expect(repo.settingsCalls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SearchPage 接入本地结果分组', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final store = MemoryKeyValueStore();
      final local = _track('a:1', title: '本地宝藏歌');
      await store.setString(
        'kesong.localMusic.v1',
        '{"version":1,"scannedAt":1700000000000,"items":[${_jsonOf(local)}]}',
      );

      final router = GoRouter(
        initialLocation: '/search',
        routes: <RouteBase>[
          GoRoute(
            path: '/search',
            builder: (context, state) => const Scaffold(body: SearchPage()),
          ),
          GoRoute(
            path: '/player',
            builder: (context, state) => const Scaffold(body: Text('PLAYER')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(store),
            localMusicRepositoryProvider.overrideWithValue(_FakeRepo()),
            cacheNativeProvider.overrideWithValue(FakeCacheNative()),
            playerEngineProvider.overrideWithValue(FakePlayerEngine()),
            musicCatalogProvider.overrideWithValue(
              buildTestCatalog(
                kugou: FakeKugouClient(),
                qq: FakeSourceClient(MusicSource.qq),
                kuwo: FakeSourceClient(MusicSource.kuwo),
              ),
            ),
            updateAutoCheckEnabledProvider.overrideWithValue(false),
            ...pluginAccountOverrides(loggedIn: false),
          ],
          child: MaterialApp.router(
            theme: buildKesongTheme(Brightness.light),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '本地宝藏');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey<String>('local-search-section')),
        findsWidgets,
      );
      expect(find.text('本地宝藏歌'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('本地更多菜单边界', () {
    testWidgets('更多菜单支持重命名文件与删除文件并同步列表', (tester) async {
      final a = _track('a:1', path: '/fake/music/old.mp3');
      final repo = _FakeRepo(initial: <LocalMusicTrack>[a]);
      await _pumpLocalPage(tester, repo, <LocalMusicTrack>[a]);
      final context = tester.element(find.byType(LocalMusicPage));
      final container = ProviderScope.containerOf(context);

      showTrackActionsSheet(context, a.toTrack());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('local-action-rename-file')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('local-rename-input')),
        '新文件名',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('local-rename-confirm')));
      await tester.pumpAndSettle();
      expect(
        container
            .read(localMusicControllerProvider)
            .tracks
            .any((t) => t.path.contains('新文件名.mp3')),
        isTrue,
      );

      final current = container
          .read(localMusicControllerProvider)
          .tracks
          .single;
      showTrackActionsSheet(context, current.toTrack());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('local-action-delete-file')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('local-delete-confirm')));
      await tester.pumpAndSettle();
      expect(container.read(localMusicControllerProvider).tracks, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('在线曲目更多菜单不显示本地文件管理项', (tester) async {
      await _pumpLocalPage(tester, _FakeRepo(), const <LocalMusicTrack>[]);
      final context = tester.element(find.byType(LocalMusicPage));
      final online = Track(
        id: 'qq:1',
        source: MusicSource.qq,
        title: '在线歌',
        artist: '歌手',
        ref: 'ref-1',
      );
      showTrackActionsSheet(context, online);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('local-action-add-playlist')), findsNothing);
      expect(find.byKey(const Key('local-action-edit-tags')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('360dp 窄屏本地音乐页曲目行带更多按钮不溢出', (tester) async {
      final a = _track('a:1');
      await _pumpLocalPage(
        tester,
        _FakeRepo(initial: <LocalMusicTrack>[a]),
        <LocalMusicTrack>[a],
        size: const Size(360, 780),
      );
      expect(
        find.byKey(const ValueKey<String>('local-track-a:1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('本地音乐健壮性修正', () {
    late Directory tempDir;
    late _FakeLocalNative native;
    late _FakeTagService tags;
    late NativeLocalMusicRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kesong_local_fix_');
      native = _FakeLocalNative();
      tags = _FakeTagService();
      repo = NativeLocalMusicRepository(native: native, tagService: tags);
    });

    tearDown(() async {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    test('iOS 容器路径重挂：Documents 路径、曲目、最近播放与当前根不变', () {
      const oldRoot = '/var/mobile/Containers/Data/Application/OLD/Documents';
      const newRoot = '/var/mobile/Containers/Data/Application/NEW/Documents';
      expect(
        rebaseDocumentsPath('$oldRoot/LocalMusic/a.mp3', newRoot),
        '$newRoot/LocalMusic/a.mp3',
      );
      expect(
        rebaseDocumentsPath('$newRoot/LocalMusic/a.mp3', newRoot),
        '$newRoot/LocalMusic/a.mp3',
      );
      expect(rebaseDocumentsPath('/tmp/other.mp3', newRoot), '/tmp/other.mp3');
      expect(rebaseDocumentsPath('', newRoot), '');
      expect(
        rebaseDocumentsPath('$oldRoot/LocalMusic/a.mp3', ''),
        '$oldRoot/LocalMusic/a.mp3',
      );

      final indexed = _track(
        'i:LocalMusic/a.mp3',
        path: '$oldRoot/LocalMusic/a.mp3',
        coverPath: '/var/mobile/Containers/Data/Application/OLD/Library/Caches/local_covers/x.jpg',
      );
      final rebased = rebaseLocalMusicTrack(indexed, newRoot, '/new/covers');
      expect(rebased.path, '$newRoot/LocalMusic/a.mp3');
      expect(rebased.coverPath, '/new/covers/x.jpg');
      expect(rebased.title, indexed.title);

      final androidTrack = _track(
        'a:1',
        path: '/storage/emulated/0/Music/a.mp3',
      );
      final untouched = rebaseLocalMusicTrack(
        androidTrack,
        newRoot,
        '/new/covers',
      );
      expect(untouched.path, androidTrack.path);
      expect(untouched.coverPath, androidTrack.coverPath);

      final recent = indexed.toTrack();
      final fixed = rebaseLocalTrackData(recent, newRoot, '/new/covers');
      expect(fixed.data['localPath'], '$newRoot/LocalMusic/a.mp3');
      expect(fixed.data['localCoverPath'], '/new/covers/x.jpg');
      final online = Track(
        id: 'kugou:1',
        source: MusicSource.kugou,
        title: 'x',
        artist: 'y',
        ref: '1',
      );
      expect(
        identical(rebaseLocalTrackData(online, newRoot, '/c'), online),
        isTrue,
      );
    });

    test('updateTags 拒绝不支持写回的格式，不向原生要权限', () async {
      final ogg = _track('a:2', path: '/music/a.ogg', ext: 'ogg');
      await expectLater(
        repo.updateTags(ogg, title: '新名字'),
        throwsA(
          isA<LocalMusicException>().having(
            (e) => e.message,
            'message',
            contains('不支持编辑标签'),
          ),
        ),
      );
      expect(native.writePermissionRequests, isEmpty);
      expect(native.preparedPaths, isEmpty);
      expect(tags.writeCalls, isEmpty);
      expect(isEditableTagExtension('ogg'), isFalse);
      expect(isEditableTagExtension('MP3'), isTrue);
    });

    test('Android 非自有文件：写副本、提交覆盖原文件，失败清理副本', () async {
      final f = _writeSampleMp3(tempDir, 'owned.mp3');
      final local = _track('a:1', path: f.path);
      final workPath = '${tempDir.path}/tag_edit/copy.mp3';
      native
        ..prepareMode = 'copy'
        ..prepareWorkPath = workPath
        ..commitResult = <String, dynamic>{
          'path': f.path,
          'size': 4321,
          'modifiedAt': 987654,
        };
      final updated = await repo.updateTags(local, title: '新歌名', artist: '');
      expect(tags.writeCalls, <String>[workPath]);
      expect(native.committedPaths, <String>[workPath]);
      expect(updated.title, '新歌名');
      expect(updated.sizeBytes, 4321);
      expect(updated.modifiedAtMs, 987654);
      expect(updated.id, local.id);

      tags.throwOnWrite = true;
      await expectLater(
        repo.updateTags(local, title: '再一次'),
        throwsA(isA<LocalMusicException>()),
      );
      expect(native.committedPaths, <String>[workPath]);
      expect(native.cancelledWorkPaths, <String>[workPath]);
    });

    test('重命名当前播放曲目：当前曲目与队列同步换新路径，本地歌单跟着改', () async {
      final store = MemoryKeyValueStore();
      final a = _track('a:1', title: '晴天', path: '/music/a.mp3');
      final b = _track('a:2', title: '稻香', path: '/music/b.mp3');
      final fakeRepo = _FakeRepo(initial: <LocalMusicTrack>[a, b]);
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(fakeRepo),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          musicCatalogProvider.overrideWithValue(
            buildTestCatalog(
              kugou: FakeKugouClient(),
              qq: FakeSourceClient(MusicSource.qq),
              kuwo: FakeSourceClient(MusicSource.kuwo),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(localMusicControllerProvider.notifier)
          .ensureLoaded();
      await container
          .read(localPlaylistsControllerProvider.notifier)
          .ensureLoaded();
      final controller = container.read(localMusicControllerProvider.notifier);
      await controller.scan();
      final playlists = container.read(
        localPlaylistsControllerProvider.notifier,
      );
      final playlist = await playlists.createPlaylist('常听');
      await playlists.addTracks(playlist!.id, <LocalMusicTrack>[a]);

      final player = container.read(playerControllerProvider.notifier);
      await player.playTrack(
        a.toTrack(),
        queue: <Track>[a.toTrack(), b.toTrack()],
        index: 0,
      );
      await _flush();
      // 最近播放里写入旧路径
      container
          .read(libraryControllerProvider.notifier)
          .touchRecent(a.toTrack());

      final renamed = await controller.renameTrack(a, '新晴天');
      expect(renamed, isNotNull);
      final state = container.read(playerControllerProvider);
      expect(state.track?.id, renamed!.toTrack().id);
      expect(state.track?.data['localPath'], renamed.path);
      expect(state.queue.map((t) => t.data['localPath']).toList(), <Object?>[
        renamed.path,
        b.path,
      ]);
      final recents = container.read(libraryControllerProvider).recents;
      expect(recents.map((t) => t.data['localPath']).toList(), <Object?>[
        renamed.path,
      ]);
      expect(
        container
            .read(localPlaylistsControllerProvider)
            .byId(playlist.id)!
            .paths,
        <String>[renamed.path],
      );

      // 删除后最近播放不再残留
      final deleted = await controller.deleteTracks(<LocalMusicTrack>[renamed]);
      expect(deleted, <String>{renamed.path});
      expect(container.read(libraryControllerProvider).recents, isEmpty);
    });
  });
}

String _jsonOf(LocalMusicTrack t) => jsonEncode(t.toJson());

Future<void> _pumpLocalPage(
  WidgetTester tester,
  _FakeRepo repo,
  List<LocalMusicTrack> initial, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final keyStore = MemoryKeyValueStore();
  await keyStore.setString(
    'kesong.localMusic.v1',
    '{"version":1,"scannedAt":1700000000000,"items":['
        '${initial.map((t) => _jsonOf(t)).join(',')}'
        ']}',
  );
  final router = GoRouter(
    initialLocation: '/local-music',
    routes: <RouteBase>[
      GoRoute(
        path: '/local-music',
        builder: (context, state) => const LocalMusicPage(),
      ),
      GoRoute(
        path: '/player',
        builder: (context, state) => const Scaffold(body: Text('PLAYER')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        keyValueStoreProvider.overrideWithValue(keyStore),
        localMusicRepositoryProvider.overrideWithValue(repo),
        cacheNativeProvider.overrideWithValue(FakeCacheNative()),
        playerEngineProvider.overrideWithValue(FakePlayerEngine()),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(
            kugou: FakeKugouClient(),
            qq: FakeSourceClient(MusicSource.qq),
            kuwo: FakeSourceClient(MusicSource.kuwo),
          ),
        ),
      ],
      child: MaterialApp.router(
        theme: buildKesongTheme(Brightness.light),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
}
