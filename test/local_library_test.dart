import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/local_music/data/local_music_repository.dart';
import 'package:kesong/features/local_music/local_collection_pages.dart';
import 'package:kesong/features/local_music/local_library_models.dart';
import 'package:kesong/features/local_music/local_music_controller.dart';
import 'package:kesong/features/local_music/local_music_models.dart';
import 'package:kesong/features/local_music/local_music_page.dart';
import 'package:kesong/features/local_music/local_playlist_pages.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fakes.dart';

LocalMusicTrack _track(
  String id, {
  required String title,
  String artist = '',
  String album = '',
  String path = '',
  String ext = 'mp3',
  int durationMs = 200000,
  int modifiedAtMs = 1700000000000,
  String coverPath = '',
}) {
  final usePath = path.isEmpty ? '/fake/LocalMusic/$id.$ext' : path;
  final name = usePath.split('/').last;
  return LocalMusicTrack(
    id: id,
    path: usePath,
    fileName: name,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    sizeBytes: 1024,
    modifiedAtMs: modifiedAtMs,
    extension: ext,
    coverPath: coverPath,
  );
}

class _FakeRepo implements LocalMusicRepository {
  _FakeRepo(this.tracks);

  final List<LocalMusicTrack> tracks;

  @override
  bool get supportsImport => false;

  @override
  bool get supportsFileManagement => true;

  @override
  bool get supportsSystemLibrary => false;

  @override
  Future<LocalLibraryAuthStatus> libraryAuthStatus() async =>
      LocalLibraryAuthStatus.unsupported;

  @override
  Future<LocalLibraryAuthStatus> requestLibraryAuthorization() async =>
      LocalLibraryAuthStatus.unsupported;

  @override
  Future<LocalMusicScanOutcome> scan() async =>
      LocalMusicScanOutcome(status: LocalMusicScanStatus.ok, tracks: tracks);

  @override
  Future<LocalMusicScanOutcome?> importFiles() async => null;

  @override
  Future<void> openSettings() async {}

  @override
  Future<LocalMusicTrack> updateTags(
    LocalMusicTrack track, {
    required String title,
    String? artist,
    String? album,
  }) async => track;

  @override
  Future<LocalMusicTrack> renameFile(
    LocalMusicTrack track,
    String newFileName,
  ) async => track;

  @override
  Future<bool> deleteFile(LocalMusicTrack track) async => true;
}

List<LocalMusicTrack> _sampleTracks() => <LocalMusicTrack>[
  _track(
    'a:1',
    title: '夜航',
    artist: '陈默',
    album: '夜航',
    path: '/samples/Documents/LocalMusic/夜航专辑/a.flac',
    ext: 'flac',
    durationMs: 246000,
    modifiedAtMs: 3000,
    coverPath: '/fake/covers/ye.jpg',
  ),
  _track(
    'a:2',
    title: '旧信',
    artist: '林小满',
    album: '旧信',
    path: '/samples/Documents/LocalMusic/华语经典/b.mp3',
    ext: 'mp3',
    durationMs: 120000,
    modifiedAtMs: 1000,
  ),
  _track(
    'a:3',
    title: '晚风',
    artist: '周屿',
    album: '晚风',
    path: '/samples/Documents/LocalMusic/华语经典/c.m4a',
    ext: 'm4a',
    durationMs: 180000,
    modifiedAtMs: 2000,
  ),
  _track(
    'a:4',
    title: '晴空',
    artist: '陈默',
    album: '夜航',
    path: '/samples/Documents/LocalMusic/夜航专辑/d.flac',
    ext: 'flac',
    durationMs: 213000,
    modifiedAtMs: 4000,
  ),
  _track(
    'a:5',
    title: '远岸',
    artist: '陈默',
    album: '夜航',
    path: '/samples/Documents/LocalMusic/e.mp3',
    ext: 'mp3',
    durationMs: 94000,
    modifiedAtMs: 500,
  ),
  _track(
    'a:6',
    title: '无题',
    path: '/storage/emulated/0/Music/f.mp3',
    ext: 'mp3',
    durationMs: 0,
    modifiedAtMs: 0,
  ),
  _track(
    'sys:1',
    title: '资料库歌',
    album: '未知专辑',
    path: 'ipod-library://item/item.mp3?id=42',
    ext: 'mp3',
    durationMs: 150000,
    modifiedAtMs: 100,
  ),
];

void main() {
  group('本地音乐排序与聚合模型', () {
    final t1 = _track(
      '1',
      title: 'Bravo',
      artist: 'Zed',
      album: 'Beta',
      ext: 'mp3',
      durationMs: 200,
      modifiedAtMs: 300,
    );
    final t2 = _track(
      '2',
      title: 'Alpha',
      artist: 'Amy',
      album: 'Alpha',
      ext: 'flac',
      durationMs: 100,
      modifiedAtMs: 100,
    );
    final t3 = _track(
      '3',
      title: 'Charlie',
      artist: '',
      album: '',
      ext: '',
      durationMs: 0,
      modifiedAtMs: 0,
    );

    List<String> sortedIds(List<LocalMusicTrack> rows, LocalTrackSort sort) =>
        sortLocalTracks(rows, sort).map((t) => t.id).toList();

    test('六个排序维度与正倒序，缺失值始终排最后', () {
      expect(
        sortedIds(<LocalMusicTrack>[
          t1,
          t2,
          t3,
        ], const LocalTrackSort(field: LocalTrackSortField.title)),
        <String>['2', '1', '3'],
      );
      expect(
        sortedIds(
          <LocalMusicTrack>[t1, t2, t3],
          const LocalTrackSort(
            field: LocalTrackSortField.title,
            descending: true,
          ),
        ),
        <String>['3', '1', '2'],
      );
      expect(
        sortedIds(<LocalMusicTrack>[
          t3,
          t1,
          t2,
        ], const LocalTrackSort(field: LocalTrackSortField.artist)),
        <String>['2', '1', '3'],
      );
      expect(
        sortedIds(
          <LocalMusicTrack>[t3, t2, t1],
          const LocalTrackSort(
            field: LocalTrackSortField.artist,
            descending: true,
          ),
        ),
        <String>['1', '2', '3'],
      );
      expect(
        sortedIds(<LocalMusicTrack>[
          t1,
          t3,
          t2,
        ], const LocalTrackSort(field: LocalTrackSortField.album)),
        <String>['2', '1', '3'],
      );
      expect(
        sortedIds(<LocalMusicTrack>[
          t1,
          t2,
          t3,
        ], const LocalTrackSort(field: LocalTrackSortField.duration)),
        <String>['2', '1', '3'],
      );
      expect(
        sortedIds(
          <LocalMusicTrack>[t1, t2, t3],
          const LocalTrackSort(
            field: LocalTrackSortField.duration,
            descending: true,
          ),
        ),
        <String>['1', '2', '3'],
      );
      expect(
        sortedIds(<LocalMusicTrack>[
          t1,
          t2,
          t3,
        ], const LocalTrackSort(field: LocalTrackSortField.recentlyAdded)),
        <String>['2', '1', '3'],
      );
      expect(
        sortedIds(<LocalMusicTrack>[
          t1,
          t2,
          t3,
        ], const LocalTrackSort(field: LocalTrackSortField.format)),
        <String>['2', '1', '3'],
      );
      expect(
        sortedIds(
          <LocalMusicTrack>[t1, t2, t3],
          const LocalTrackSort(
            field: LocalTrackSortField.format,
            descending: true,
          ),
        ),
        <String>['1', '2', '3'],
      );
    });

    test('同值保持原顺序，排序 JSON 容错并回退默认', () {
      final a = _track('a', title: 'Same', artist: '一人');
      final b = _track('b', title: 'Same', artist: '一人');
      final rows = sortLocalTracks(<LocalMusicTrack>[
        b,
        a,
      ], const LocalTrackSort());
      expect(rows.map((t) => t.id), <String>['b', 'a']);
      const sort = LocalTrackSort(
        field: LocalTrackSortField.artist,
        descending: true,
      );
      expect(LocalTrackSort.fromJson(sort.toJson()), sort);
      expect(
        LocalTrackSort.fromJson(<String, Object?>{'field': 'bad'}),
        LocalTrackSort.defaults,
      );
      expect(LocalTrackSort.fromJson('oops'), LocalTrackSort.defaults);
    });

    test('专辑按名称聚合，未知专辑单独归组，封面优先已有封面', () {
      final tracks = _sampleTracks();
      final albums = groupLocalAlbums(tracks);
      expect(albums.length, 4);
      final night = albums.firstWhere((a) => a.key == '夜航');
      expect(night.count, 3);
      expect(night.artistLabel, '陈默');
      expect(night.coverPath, '/fake/covers/ye.jpg');
      expect(night.displayTitle, '夜航');
      final unknown = albums.firstWhere((a) => a.unknown);
      expect(unknown.count, 2);
      expect(unknown.displayTitle, '未命名专辑（2 首）');
      expect(unknown.artistLabel, '未知歌手');
      expect(unknown.coverPath, '');
      final asc = sortLocalAlbums(albums);
      final desc = sortLocalAlbums(albums, descending: true);
      expect(
        desc.map((a) => a.key).toList(),
        asc.reversed.map((a) => a.key).toList(),
      );
      expect(filterLocalAlbums(albums, '陈默').map((a) => a.key), <String>['夜航']);
      expect(filterLocalAlbums(albums, '旧信').single.key, '旧信');
      expect(filterLocalAlbums(albums, '未命名').single.unknown, isTrue);
      // 搜专辑内曲名也要命中所属专辑，和歌曲/歌手搜索保持一致。
      expect(filterLocalAlbums(albums, '晴空').single.key, '夜航');
      expect(filterLocalAlbums(albums, '晚风').single.key, '晚风');
    });

    test('歌手按完整字段聚合，未知歌手固定排最后，多歌手不拆分', () {
      final tracks = <LocalMusicTrack>[
        ..._sampleTracks(),
        _track('m:1', title: '合唱', artist: 'A / B', album: '合辑'),
      ];
      final artists = groupLocalArtists(tracks);
      expect(artists.where((a) => a.key == 'a / b').single.count, 1);
      expect(artists.any((a) => a.key == 'a'), isFalse);
      expect(artists.any((a) => a.key == 'b'), isFalse);
      final chen = artists.firstWhere((a) => a.name == '陈默');
      expect(chen.count, 3);
      expect(chen.albumCount, 1);
      final unknown = artists.firstWhere((a) => a.unknown);
      expect(unknown.name, '未知歌手');
      expect(unknown.count, 2);
      expect(unknown.albumCount, 0);
      expect(artists.last.unknown, isTrue);
      final desc = sortLocalArtists(artists, descending: true);
      expect(desc.last.unknown, isTrue);
      expect(filterLocalArtists(artists, '陈默').single.name, '陈默');
      expect(filterLocalArtists(artists, '未知').single.unknown, isTrue);
    });

    test('文件夹按 LocalMusic 相对目录聚合，根目录靠后，资料库只读最后', () {
      final folders = groupLocalFolders(_sampleTracks());
      expect(folders.length, 5);
      final night = folders.firstWhere((f) => f.key == 'localmusic:夜航专辑');
      expect(night.name, '夜航专辑');
      expect(night.relativePath, 'LocalMusic/夜航专辑');
      expect(night.count, 2);
      expect(night.subtitle, 'LocalMusic/夜航专辑 · 2 首');
      final root = folders.firstWhere((f) => f.key == 'localmusic:root');
      expect(root.name, 'LocalMusic（根目录）');
      expect(root.root, isTrue);
      expect(root.relativePath, 'LocalMusic');
      final music = folders.firstWhere(
        (f) => f.key == 'dir:/storage/emulated/0/Music',
      );
      expect(music.name, 'Music');
      final system = folders.last;
      expect(system.readonly, isTrue);
      expect(system.name, 'Apple Music 资料库');
      expect(system.subtitle, '系统资料库曲目 · 1 首 · 只读');
      final nonSystem = folders.take(folders.length - 1).toList();
      expect(nonSystem.last.root, isTrue);
      expect(filterLocalFolders(folders, '华语').single.name, '华语经典');
      expect(filterLocalFolders(folders, '资料库').single.readonly, isTrue);
    });

    test('不同层级同名文件夹保留为两个分组', () {
      final folders = groupLocalFolders(<LocalMusicTrack>[
        _track('x:1', title: '甲', path: '/Documents/LocalMusic/合集/a.mp3'),
        _track('x:2', title: '乙', path: '/Documents/LocalMusic/旧/合集/b.mp3'),
      ]);
      final same = folders.where((f) => f.name == '合集').toList();
      expect(same.length, 2);
      expect(same.map((f) => f.relativePath).toSet(), <String>{
        'LocalMusic/合集',
        'LocalMusic/旧/合集',
      });
      expect(
        localCollectionLocation(LocalCollectionType.album, '夜航'),
        contains('type=album'),
      );
      expect(
        localCollectionLocation(LocalCollectionType.album, '夜航'),
        contains('key='),
      );
    });
  });

  group('本地音乐排序持久化', () {
    test('setSort 落盘并在下次启动恢复，displayTracks 按排序展示', () async {
      final store = MemoryKeyValueStore();
      final tracks = <LocalMusicTrack>[
        _track('a', title: 'Bravo', artist: 'Zed', durationMs: 200),
        _track('b', title: 'Alpha', artist: 'Amy', durationMs: 100),
      ];
      await store.setString(
        kLocalMusicIndexKey,
        jsonEncode(<String, Object?>{
          'version': 2,
          'scannedAt': 1700000000000,
          'items': tracks.map((t) => t.toJson()).toList(),
        }),
      );
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(_FakeRepo(tracks)),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(localMusicControllerProvider, (_, _) {});
      addTearDown(sub.close);
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      var state = container.read(localMusicControllerProvider);
      expect(state.sort, LocalTrackSort.defaults);
      expect(state.displayTracks.map((t) => t.id), <String>['b', 'a']);

      await container
          .read(localMusicControllerProvider.notifier)
          .setSort(
            const LocalTrackSort(
              field: LocalTrackSortField.duration,
              descending: true,
            ),
          );
      state = container.read(localMusicControllerProvider);
      expect(state.displayTracks.map((t) => t.id), <String>['a', 'b']);
      expect(await store.getString(kLocalMusicSortKey), contains('duration'));
      expect(await store.getString(kLocalMusicSortKey), contains('true'));

      final container2 = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(_FakeRepo(tracks)),
        ],
      );
      addTearDown(container2.dispose);
      final sub2 = container2.listen(localMusicControllerProvider, (_, _) {});
      addTearDown(sub2.close);
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(
        container2.read(localMusicControllerProvider).sort,
        const LocalTrackSort(
          field: LocalTrackSortField.duration,
          descending: true,
        ),
      );

      // 排序偏好损坏时回退默认，不阻断曲库恢复。
      await store.setString(kLocalMusicSortKey, '{broken');
      final container3 = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          localMusicRepositoryProvider.overrideWithValue(_FakeRepo(tracks)),
        ],
      );
      addTearDown(container3.dispose);
      final sub3 = container3.listen(localMusicControllerProvider, (_, _) {});
      addTearDown(sub3.close);
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(
        container3.read(localMusicControllerProvider).sort,
        LocalTrackSort.defaults,
      );
    });
  });

  group('本地音乐分类浏览界面', () {
    Future<void> pumpPage(
      WidgetTester tester, {
      List<LocalMusicTrack>? tracks,
      Size size = const Size(390, 844),
      String initialLocation = '/local-music',
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final data = tracks ?? _sampleTracks();
      final store = MemoryKeyValueStore();
      await store.setString(
        kLocalMusicIndexKey,
        jsonEncode(<String, Object?>{
          'version': 2,
          'scannedAt': 1700000000000,
          'items': data.map((t) => t.toJson()).toList(),
        }),
      );
      final router = GoRouter(
        initialLocation: initialLocation,
        routes: <RouteBase>[
          GoRoute(
            path: '/local-music',
            builder: (context, state) => const LocalMusicPage(),
          ),
          GoRoute(
            path: '/local-music/collection',
            builder: (context, state) => LocalCollectionDetailPage(
              type:
                  LocalCollectionType.fromName(
                    state.uri.queryParameters['type'],
                  ) ??
                  LocalCollectionType.album,
              collectionKey: state.uri.queryParameters['key'] ?? '',
            ),
          ),
          GoRoute(
            path: '/local-music/playlist/:id',
            builder: (context, state) => LocalPlaylistDetailPage(
              playlistId: state.pathParameters['id'] ?? '',
            ),
          ),
          GoRoute(
            path: '/player',
            builder: (context, state) => const Scaffold(
              key: Key('fake-player-page'),
              body: Text('PLAYER'),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(store),
            localMusicRepositoryProvider.overrideWithValue(_FakeRepo(data)),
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

    testWidgets('五段入口、专辑/歌手/文件夹视图与共用合集详情页', (tester) async {
      await pumpPage(tester);
      for (final key in <String>[
        'local-music-tab-songs',
        'local-music-tab-albums',
        'local-music-tab-artists',
        'local-music-tab-folders',
        'local-music-tab-playlists',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget);
      }

      // 歌曲页默认按歌名正序，标题与摘要行正确。
      expect(find.textContaining('共 7 首 · 按歌名正序'), findsOneWidget);

      // 专辑网格：点击进合集详情，曲目齐全。
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-albums')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-albums-list')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-album-夜航')),
        findsOneWidget,
      );
      expect(find.text('未命名专辑（2 首）'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('local-album-夜航')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-collection-detail-list')),
        findsOneWidget,
      );
      expect(find.text('专辑'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('local-collection-track-a:1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-collection-track-a:4')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-collection-track-a:2')),
        findsNothing,
      );

      // 返回本地音乐，切到歌手：点进歌手详情展示专辑小卡与歌曲。
      final router = GoRouter.of(
        tester.element(find.byType(LocalCollectionDetailPage)),
      );
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-artists')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-artists-list')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-artist-陈默')),
        findsOneWidget,
      );
      expect(find.textContaining('未填歌手标签'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('local-artist-陈默')));
      await tester.pumpAndSettle();
      expect(find.text('歌手'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('local-collection-album-夜航')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-collection-track-a:1')),
        findsOneWidget,
      );

      // 返回后切到文件夹：按 LocalMusic 相对路径展示，点进详情。
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-folders')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-folders-list')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-folder-localmusic:夜航专辑')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-folder-localmusic:root')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-folder-system:apple-music')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('local-folder-localmusic:夜航专辑')),
      );
      await tester.pumpAndSettle();
      expect(find.text('文件夹'), findsOneWidget);
      expect(find.textContaining('LocalMusic/夜航专辑 · 2 首'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('排序弹层切换维度与方向并记住选择，搜索按当前 Tab 过滤', (tester) async {
      await pumpPage(tester);
      expect(find.textContaining('按歌名正序'), findsWidgets);

      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-sort-pill')),
      );
      await tester.pumpAndSettle();
      expect(find.text('排序方式'), findsOneWidget);
      expect(find.text('最近添加'), findsOneWidget);
      expect(find.text('格式'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('local-sort-field-artist')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('local-sort-order-desc')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('按歌手倒序'), findsWidgets);
      final context = tester.element(find.byType(LocalMusicPage));
      final container = ProviderScope.containerOf(context);
      expect(
        container.read(localMusicControllerProvider).sort,
        const LocalTrackSort(
          field: LocalTrackSortField.artist,
          descending: true,
        ),
      );

      // 点遮罩收起弹层。
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('排序方式'), findsNothing);

      // 专辑页搜索：命中的专辑保留，不命中的专辑隐藏，空结果给出清空入口。
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-albums')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '陈默');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-album-夜航')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-album-旧信')),
        findsNothing,
      );
      await tester.enterText(find.byType(TextField), '不存在的专辑');
      await tester.pumpAndSettle();
      expect(find.text('没有找到这张本地专辑'), findsOneWidget);
      await tester.tap(find.text('清空搜索'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-album-旧信')),
        findsOneWidget,
      );

      // 专辑/歌手排序胶囊切换正倒序（不弹层）。
      await tester.tap(
        find.byKey(const ValueKey<String>('local-albums-sort-pill')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('按专辑名倒序'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-artists')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('local-artists-sort-pill')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('按歌手名倒序'), findsOneWidget);

      // 切 Tab 会清空搜索词，不把上一个 Tab 的过滤带到新 Tab。
      await tester.enterText(find.byType(TextField), '陈默');
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-folders')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-folder-localmusic:root')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('不存在的合集显示已消失空态，可从按钮返回', (tester) async {
      await pumpPage(
        tester,
        initialLocation: '/local-music/collection?type=album&key=missing',
      );
      expect(find.text('这个本地合集已经不存在了'), findsOneWidget);
      expect(find.text('返回'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏五段视图、排序抽屉与合集详情均不溢出', (tester) async {
      await pumpPage(tester, size: const Size(844, 390));
      // 歌曲页横屏：顶部五段 + 搜索 + 播放胶囊 + 排序，两列曲目。
      expect(
        find.byKey(const ValueKey<String>('land-local-play-all')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-music-sort-pill')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-sort-pill')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('kesong-sheet-landscape-drawer')),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-albums')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-albums-list')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('local-album-夜航')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey<String>('local-album-夜航')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('local-collection-detail-list')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('land-local-collection-play-all')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      final router = GoRouter.of(
        tester.element(find.byType(LocalCollectionDetailPage)),
      );
      router.pop();
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-artists')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-folders')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(const ValueKey<String>('local-music-tab-playlists')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('360dp 窄屏五段视图不溢出', (tester) async {
      await pumpPage(tester, size: const Size(360, 800));
      for (final suffix in <String>[
        'albums',
        'artists',
        'folders',
        'playlists',
      ]) {
        await tester.tap(
          find.byKey(ValueKey<String>('local-music-tab-$suffix')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  });
}
