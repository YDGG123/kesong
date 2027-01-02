import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/local_music/data/local_music_repository.dart';
import 'package:kesong/features/local_music/local_music_controller.dart';
import 'package:kesong/features/local_music/local_music_models.dart';
import 'package:kesong/features/local_music/local_music_page.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';

import 'support/fakes.dart';

LocalMusicTrack _localTrack(
  String id, {
  String title = '晴天',
  String artist = '周杰伦',
  String album = '叶惠美',
  String fileName = 'qingtian.mp3',
  String ext = 'mp3',
  int durationMs = 269000,
}) {
  return LocalMusicTrack(
    id: id,
    path: '/fake/music/$fileName',
    fileName: fileName,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    sizeBytes: 4096,
    modifiedAtMs: 1700000000000,
    extension: ext,
  );
}

class _FakeLocalMusicRepository implements LocalMusicRepository {
  _FakeLocalMusicRepository({
    this.supportsImport = false,
    this.scanOutcome = const LocalMusicScanOutcome(
      status: LocalMusicScanStatus.ok,
    ),
  });

  @override
  bool supportsImport;

  LocalMusicScanOutcome scanOutcome;
  LocalMusicScanOutcome? importOutcome;
  Object? scanError;
  int scanCalls = 0;
  int importCalls = 0;
  int settingsCalls = 0;

  @override
  Future<LocalMusicScanOutcome> scan() async {
    scanCalls++;
    if (scanError != null) throw scanError!;
    return scanOutcome;
  }

  @override
  Future<LocalMusicScanOutcome?> importFiles() async {
    importCalls++;
    if (scanError != null) throw scanError!;
    return importOutcome;
  }

  @override
  bool supportsFileManagement = true;

  @override
  bool supportsSystemLibrary = false;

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
  Future<void> openSettings() async {
    settingsCalls++;
  }

  Future<LocalMusicTrack> Function(LocalMusicTrack, String, String?, String?)?
  updateTagsHandler;
  Future<LocalMusicTrack> Function(LocalMusicTrack, String)? renameHandler;
  Future<bool> Function(LocalMusicTrack)? deleteHandler;
  final List<String> deletedPaths = <String>[];

  @override
  Future<LocalMusicTrack> updateTags(
    LocalMusicTrack track, {
    required String title,
    String? artist,
    String? album,
  }) async {
    final handler = updateTagsHandler;
    if (handler != null) return handler(track, title, artist, album);
    throw const LocalMusicException('不支持改标签');
  }

  @override
  Future<LocalMusicTrack> renameFile(
    LocalMusicTrack track,
    String newFileName,
  ) async {
    final handler = renameHandler;
    if (handler != null) return handler(track, newFileName);
    throw const LocalMusicException('不支持重命名');
  }

  @override
  Future<bool> deleteFile(LocalMusicTrack track) async {
    final handler = deleteHandler;
    if (handler != null) return handler(track);
    deletedPaths.add(track.path);
    return true;
  }
}

Future<void> _flush() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('本地音乐模型与搜索', () {
    test('格式化时长与文件名兜底', () {
      expect(formatLocalDuration(0), '--:--');
      expect(formatLocalDuration(269000), '04:29');
      expect(formatLocalDuration(3723000), '1:02:03');
      final track = LocalMusicTrack.fromJson(<String, Object?>{
        'id': 'a:1',
        'path': '/Music/周杰伦 - 晴天.flac',
        'title': '晴天',
        'artist': '',
        'album': '叶惠美',
        'durationMs': 269000,
        'size': 4096,
        'modifiedAt': 123,
        'ext': 'FLAC',
      });
      expect(track, isNotNull);
      expect(track!.extension, 'flac');
      expect(track.formatLabel, 'FLAC');
      expect(track.displayArtist, '未知歌手');
      final asTrack = track.toTrack();
      expect(asTrack.id, 'local:a:1');
      expect(asTrack.source, MusicSource.local);
      expect(asTrack.data['localPath'], '/Music/周杰伦 - 晴天.flac');
      expect(asTrack.duration, 269);
    });

    test('搜索按歌名、歌手、专辑、文件名命中，多词需全部命中并排序', () {
      final tracks = <LocalMusicTrack>[
        _localTrack('1', title: '晴天', artist: '周杰伦', fileName: 'qingtian.mp3'),
        _localTrack(
          '2',
          title: '稻香',
          artist: '周杰伦',
          fileName: 'daoxiang.flac',
          ext: 'flac',
        ),
        _localTrack(
          '3',
          title: '夜曲',
          artist: '周杰伦',
          album: '十一月的萧邦',
          fileName: '夜曲.mp3',
        ),
        _localTrack('4', title: '晴天', artist: '其他歌手', fileName: 'other.mp3'),
      ];
      expect(
        filterLocalTracks(tracks, '周杰伦').map((t) => t.id).toSet(),
        <String>{'1', '2', '3'},
      );
      expect(filterLocalTracks(tracks, '晴天').map((t) => t.id), <String>[
        '1',
        '4',
      ]);
      expect(filterLocalTracks(tracks, '周杰伦 稻香').map((t) => t.id), <String>[
        '2',
      ]);
      expect(filterLocalTracks(tracks, 'daoxiang').map((t) => t.id), <String>[
        '2',
      ]);
      expect(filterLocalTracks(tracks, '十一月的萧邦').map((t) => t.id), <String>[
        '3',
      ]);
      expect(filterLocalTracks(tracks, '不存在'), isEmpty);
      expect(filterLocalTracks(tracks, '   '), tracks);
    });
  });

  group('本地音乐控制器', () {
    test('首次进入自动扫描并写入索引；再次启动走索引不重复扫描', () async {
      final store = MemoryKeyValueStore();
      final repo = _FakeLocalMusicRepository(
        scanOutcome: LocalMusicScanOutcome(
          status: LocalMusicScanStatus.ok,
          tracks: <LocalMusicTrack>[
            _localTrack('a:1', title: '晴天'),
            _localTrack('a:2', title: '稻香'),
          ],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(localMusicControllerProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();

      await container.read(localMusicControllerProvider.notifier).enterPage();
      await _flush();

      expect(repo.scanCalls, 1);
      var state = container.read(localMusicControllerProvider);
      expect(state.status, LocalMusicStatus.ready);
      expect(state.tracks.map((t) => t.title), <String>['晴天', '稻香']);
      expect(state.scannedAt, isNotNull);
      final stored = await store.getString(kLocalMusicIndexKey);
      expect(stored, contains('晴天'));

      // 模拟下一次冷启动：同一份存储已含当天索引，进入页面不再自动扫描。
      final repo2 = _FakeLocalMusicRepository();
      final container2 = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(repo2),
        ],
      );
      addTearDown(container2.dispose);
      final sub2 = container2.listen(localMusicControllerProvider, (_, _) {});
      addTearDown(sub2.close);
      await _flush();
      await container2.read(localMusicControllerProvider.notifier).enterPage();
      await _flush();

      expect(repo2.scanCalls, 0);
      state = container2.read(localMusicControllerProvider);
      expect(state.tracks.length, 2);
      expect(state.loaded, isTrue);
      expect(state.status, LocalMusicStatus.ready);
    });

    test('无权限时进入 permissionDenied，授权后重新扫描恢复', () async {
      final store = MemoryKeyValueStore();
      final repo = _FakeLocalMusicRepository(
        scanOutcome: const LocalMusicScanOutcome(
          status: LocalMusicScanStatus.permissionDenied,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(localMusicControllerProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();
      await container.read(localMusicControllerProvider.notifier).enterPage();
      await _flush();
      expect(
        container.read(localMusicControllerProvider).status,
        LocalMusicStatus.permissionDenied,
      );

      repo.scanOutcome = LocalMusicScanOutcome(
        status: LocalMusicScanStatus.ok,
        tracks: <LocalMusicTrack>[_localTrack('a:3', title: '夜曲')],
      );
      await container.read(localMusicControllerProvider.notifier).scan();
      await _flush();
      final state = container.read(localMusicControllerProvider);
      expect(state.status, LocalMusicStatus.ready);
      expect(state.tracks.single.title, '夜曲');
    });

    test('导入文件合并曲库；取消导入不改列表；搜索查询可过滤', () async {
      final store = MemoryKeyValueStore();
      final repo = _FakeLocalMusicRepository(
        supportsImport: true,
        scanOutcome: LocalMusicScanOutcome(
          status: LocalMusicScanStatus.ok,
          tracks: <LocalMusicTrack>[_localTrack('a:1', title: '晴天')],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(localMusicControllerProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();
      final controller = container.read(localMusicControllerProvider.notifier);
      await controller.enterPage();
      await _flush();

      controller.setQuery('周杰伦');
      expect(
        container.read(localMusicControllerProvider).visibleTracks.single.title,
        '晴天',
      );

      repo.importOutcome = null;
      await controller.importFiles();
      await _flush();
      expect(repo.importCalls, 1);
      expect(container.read(localMusicControllerProvider).tracks.length, 1);

      repo.importOutcome = LocalMusicScanOutcome(
        status: LocalMusicScanStatus.ok,
        tracks: <LocalMusicTrack>[
          _localTrack('a:1', title: '晴天'),
          _localTrack('i:LocalMusic/new.flac', title: '新导入', ext: 'flac'),
        ],
      );
      await controller.importFiles();
      await _flush();
      final state = container.read(localMusicControllerProvider);
      expect(state.tracks.map((t) => t.title), <String>['晴天', '新导入']);
      expect(state.importing, isFalse);
      expect(state.error, isNull);
    });

    test('扫描失败但已有曲库时保留旧列表并带错误提示', () async {
      final store = MemoryKeyValueStore();
      final repo = _FakeLocalMusicRepository(
        scanOutcome: LocalMusicScanOutcome(
          status: LocalMusicScanStatus.ok,
          tracks: <LocalMusicTrack>[_localTrack('a:1', title: '晴天')],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(localMusicControllerProvider, (_, _) {});
      addTearDown(sub.close);
      await _flush();
      final controller = container.read(localMusicControllerProvider.notifier);
      await controller.enterPage();
      await _flush();

      repo.scanError = const LocalMusicException('扫描出错了');
      await controller.scan();
      await _flush();
      final state = container.read(localMusicControllerProvider);
      expect(state.status, LocalMusicStatus.ready);
      expect(state.tracks.single.title, '晴天');
      expect(state.error, '扫描出错了');
      expect(state.scanning, isFalse);
    });
  });

  group('本地文件播放分支', () {
    late Directory tempDir;
    late FakePlayerEngine engine;
    late PlaybackClock clock;
    late ProviderContainer container;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kesong_local_music_');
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
        ],
      );
      // 触发构建
      container.read(playerControllerProvider);
      await _flush();
    });

    tearDown(() async {
      container.dispose();
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    Track localTrack(String path, {String id = 'local:a:1'}) {
      return Track(
        id: id,
        source: MusicSource.local,
        title: '本地晴天',
        artist: '周杰伦',
        ref: path,
        album: '叶惠美',
        duration: 269,
        data: <String, dynamic>{'localPath': path, 'localExt': 'mp3'},
      );
    }

    test('本地曲目直接以 file:// 交给原生引擎，跳过在线取流与歌词', () async {
      final file = File('${tempDir.path}/local.mp3');
      await file.writeAsBytes(<int>[1, 2, 3, 4]);
      final controller = container.read(playerControllerProvider.notifier);
      final track = localTrack(file.path);
      await controller.playTrack(track);
      await _flush();

      final state = container.read(playerControllerProvider);
      expect(state.status, PlaybackStatus.playing);
      expect(state.track, track);
      expect(state.resolveNote, '本地音乐');
      expect(state.playbackSource, MusicSource.local);
      expect(state.resolverName, isNull);
      expect(state.lyricStatus, LyricLoadStatus.empty);
      expect(engine.loads.length, 1);
      expect(engine.loads.single.url, Uri.file(file.path).toString());
      expect(engine.loads.single.title, '本地晴天');
      expect(engine.calls, contains('play'));
      // 本地播放写入最近播放，便于接着听。
      expect(
        container.read(libraryControllerProvider).recents.first.id,
        track.id,
      );
    });

    test('文件不存在时停在错误态，不调用引擎也不自动换源', () async {
      final controller = container.read(playerControllerProvider.notifier);
      final missing = localTrack('${tempDir.path}/missing.mp3');
      await controller.playTrack(missing);
      await _flush();

      final state = container.read(playerControllerProvider);
      expect(state.status, PlaybackStatus.error);
      expect(state.errorMessage, contains('本地文件已移动或已删除'));
      expect(engine.loads, isEmpty);
      expect(
        container
            .read(libraryControllerProvider)
            .recents
            .any((track) => track.id == missing.id),
        isFalse,
      );
    });
  });

  group('本地音乐页面', () {
    Future<void> pumpPage(
      WidgetTester tester,
      _FakeLocalMusicRepository repo, {
      Size logicalSize = const Size(390, 844),
      double ratio = 3,
    }) async {
      tester.view.physicalSize = logicalSize * ratio;
      tester.view.devicePixelRatio = ratio;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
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
            home: const LocalMusicPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('展示本地曲库并支持输入搜索过滤', (tester) async {
      final repo = _FakeLocalMusicRepository(
        scanOutcome: LocalMusicScanOutcome(
          status: LocalMusicScanStatus.ok,
          tracks: <LocalMusicTrack>[
            _localTrack('a:1', title: '晴天'),
            _localTrack('a:2', title: '稻香', fileName: 'daoxiang.mp3'),
          ],
        ),
      );
      await pumpPage(tester, repo);
      expect(repo.scanCalls, 1);
      expect(find.text('本地音乐'), findsOneWidget);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('稻香'), findsOneWidget);
      expect(find.textContaining('本机 2 首'), findsOneWidget);

      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '稻香');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-track-a:2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-track-a:1')),
        findsNothing,
      );
      expect(find.textContaining('找到 1 首'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '找不到的歌');
      await tester.pumpAndSettle();
      expect(find.text('没有找到这首本地歌'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('未授权时展示授权引导，点击可重新申请', (tester) async {
      final repo = _FakeLocalMusicRepository(
        scanOutcome: const LocalMusicScanOutcome(
          status: LocalMusicScanStatus.permissionDenied,
        ),
      );
      await pumpPage(tester, repo);
      expect(find.text('允许可颂读取本地音乐'), findsOneWidget);
      expect(find.text('重新授权'), findsOneWidget);
      expect(find.text('去系统设置'), findsOneWidget);

      repo.scanOutcome = LocalMusicScanOutcome(
        status: LocalMusicScanStatus.ok,
        tracks: <LocalMusicTrack>[_localTrack('a:1', title: '晴天')],
      );
      await tester.tap(find.text('重新授权'));
      await tester.pumpAndSettle();
      expect(repo.scanCalls, 2);
      expect(find.text('晴天'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏展示本地曲库且不溢出', (tester) async {
      final repo = _FakeLocalMusicRepository(
        supportsImport: true,
        scanOutcome: LocalMusicScanOutcome(
          status: LocalMusicScanStatus.ok,
          tracks: <LocalMusicTrack>[
            _localTrack('a:1', title: '晴天'),
            _localTrack('a:2', title: '稻香', fileName: 'daoxiang.mp3'),
          ],
        ),
      );
      await pumpPage(tester, repo, logicalSize: const Size(844, 390), ratio: 2);
      expect(repo.scanCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('local-track-a:1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-music-search')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('空曲库引导导入或扫描', (tester) async {
      final repo = _FakeLocalMusicRepository(
        supportsImport: true,
        scanOutcome: const LocalMusicScanOutcome(
          status: LocalMusicScanStatus.ok,
        ),
      );
      await pumpPage(tester, repo);
      expect(find.text('还没有本地音乐'), findsOneWidget);
      expect(find.text('导入音频'), findsOneWidget);
      expect(find.textContaining('我的 iPhone'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
