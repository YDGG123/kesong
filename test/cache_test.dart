import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/data/cache_native.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/library/models/cache_limit.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/library/models/library_models.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/engine/player_engine.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/data/source_registry.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

Track _track(
  String ref, {
  String title = '测试歌曲',
  String artist = '歌手',
  double seconds = 100,
  String? cover,
}) {
  return Track(
    id: 'kugou:$ref',
    source: MusicSource.kugou,
    title: title,
    artist: artist,
    ref: ref,
    cover: cover,
    duration: seconds,
  );
}

String _safeName(String key) => key.replaceAll(RegExp(r'[:/\\?%*|"<>]'), '_');

CacheEntry _entry(
  Track track, {
  int size = 1024 * 1000,
  int atime = 100,
  String? lrc,
  String? coverPath,
  String viaSource = 'kugou',
  String? viaResolver,
  int? bitrate,
  int? kbps,
  String? file,
  String? lyricFormat,
  bool legacy = false,
  bool downloaded = false,
}) {
  return CacheEntry(
    id: track.id,
    track: track,
    file: file ?? '/fake/audio/${_safeName(track.id)}.m4a',
    size: size,
    addedAt: atime,
    atime: atime,
    viaSource: viaSource,
    viaRef: track.ref,
    viaResolver: viaResolver,
    coverPath: coverPath,
    lrc: lrc,
    lyricFormat: lyricFormat,
    lyricV: lrc == null ? null : 2,
    bitrate: bitrate,
    kbps: kbps,
    duration: track.duration,
    resolveRev: legacy ? null : kCacheResolveRev,
    downloaded: downloaded,
  );
}

Future<void> _waitFor(bool Function() condition, {String? reason}) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail(reason ?? '等待条件超时');
}

class _LikedCloudController extends CloudLibraryController {
  _LikedCloudController(this.liked);

  final List<Track> liked;

  @override
  CloudLibraryState build() => CloudLibraryState(likedTracks: liked);
}

class _CacheHarness {
  _CacheHarness({
    MemoryKeyValueStore? store,
    FakeCacheNative? native,
    int? limit,
    List<Track> likedTracks = const <Track>[],
    bool realCloud = false,
    FakeCloudGateway? gateway,
  }) : store = store ?? MemoryKeyValueStore(),
       native = native ?? FakeCacheNative() {
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        cacheNativeProvider.overrideWithValue(this.native),
        if (realCloud)
          ...pluginAccountOverrides(
            loggedIn: true,
            gateway: gateway ?? (FakeCloudGateway()..failFetchTracks = true),
          )
        else
          cloudLibraryControllerProvider.overrideWith(
            () => _LikedCloudController(likedTracks),
          ),
        if (limit != null) cacheLimitBytesProvider.overrideWithValue(limit),
      ],
    );
    addTearDown(container.dispose);
  }

  final MemoryKeyValueStore store;
  final FakeCacheNative native;
  late final ProviderContainer container;

  CacheController get controller =>
      container.read(cacheControllerProvider.notifier);
  CacheState get state => container.read(cacheControllerProvider);

  Future<void> boot() async {
    container.read(cacheControllerProvider);
    await controller.ensureReady();
    await _waitFor(() => state.ready, reason: '缓存控制器初始化超时');
    // 让对账收尾（写索引、淘汰、注册事件监听）先跑完。
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _PlayerCacheHarness {
  _PlayerCacheHarness({
    MemoryKeyValueStore? store,
    FakeCacheNative? native,
    void Function(FakeKugouClient client)? configure,
    int? limit,
    Duration? lowFallbackGrace,
    List<CommunityResolver> resolvers = const <CommunityResolver>[],
    Duration? backgroundUpgradeGrace,
    Duration? nextTrackPrefetchGrace,
  }) : store = store ?? MemoryKeyValueStore(),
       native = native ?? FakeCacheNative(),
       engine = FakePlayerEngine(),
       kugou = FakeKugouClient() {
    configure?.call(kugou);
    clock = PlaybackClock(nowMicros: () => now);
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        cacheNativeProvider.overrideWithValue(this.native),
        if (limit != null) cacheLimitBytesProvider.overrideWithValue(limit),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        if (backgroundUpgradeGrace != null)
          backgroundCacheUpgradeGraceProvider.overrideWithValue(
            backgroundUpgradeGrace,
          ),
        if (nextTrackPrefetchGrace != null)
          nextTrackPrefetchGraceProvider.overrideWithValue(
            nextTrackPrefetchGrace,
          ),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(
            kugou: kugou,
            resolvers: resolvers,
            lowFallbackGrace: lowFallbackGrace,
          ),
        ),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
      ],
    );
    addTearDown(() {
      container.dispose();
      clock.dispose();
    });
  }

  final MemoryKeyValueStore store;
  final FakeCacheNative native;
  final FakePlayerEngine engine;
  final FakeKugouClient kugou;
  late final PlaybackClock clock;
  late final ProviderContainer container;
  int now = 0;

  PlayerController get controller =>
      container.read(playerControllerProvider.notifier);
  PlayerState get state => container.read(playerControllerProvider);
  CacheState get cache => container.read(cacheControllerProvider);
  LibraryState get library => container.read(libraryControllerProvider);

  Future<void> boot() async {
    container.read(playerControllerProvider);
    container.read(libraryControllerProvider);
    await container.read(libraryControllerProvider.notifier).ensureReady();
    await container.read(cacheControllerProvider.notifier).ensureReady();
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('离线缓存控制器', () {
    test('启动对账：保留有文件的条目、丢弃缺失文件、清掉原生里的孤儿文件', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      final a = _track('A');
      final b = _track('B');
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          a.id: _entry(a, size: 999).toJson(),
          b.id: _entry(b).toJson(),
        }),
      );
      native.putFile(a.id, 2048);
      native.putFile('orphan:file', 99);
      native.putFile('kugou:B#up', 50);

      final h = _CacheHarness(store: store, native: native);
      await h.boot();
      expect(h.state.ready, isTrue);
      expect(h.state.available, isTrue);
      expect(h.state.coverDir, native.coverDir);
      expect(h.state.entries.keys, <String>[a.id]);
      final kept = h.state.entries[a.id]!;
      expect(kept.file, '/fake/audio/kugou_A.m4a');
      expect(kept.size, 2048);
      expect(native.files.keys, <String>[_safeName(a.id)]);
      expect(
        native.deletedKeys,
        containsAll(<String>['orphan_file', 'kugou_B#up']),
      );
      final saved = jsonDecode((await store.getString(kCacheIndexKey))!);
      expect((saved as Map).keys, <String>[a.id]);
    });

    test('旧版取流留下的酷狗高品/无损缓存（没有 rv）启动作废并删文件，标准音质和别的源保留', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      final hi = _track('HI');
      final lossless = _track('SQ');
      final std = _track('STD');
      final qq = _track('QQ');
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          hi.id: _entry(hi, legacy: true, kbps: 320, bitrate: 320000).toJson(),
          lossless.id: _entry(
            lossless,
            legacy: true,
            kbps: 900,
            bitrate: 999000,
          ).toJson(),
          std.id: _entry(
            std,
            legacy: true,
            kbps: 128,
            bitrate: 128000,
          ).toJson(),
          qq.id: _entry(
            qq,
            legacy: true,
            viaSource: 'qq',
            kbps: 900,
            bitrate: 999000,
          ).toJson(),
        }),
      );
      native.putFile(hi.id, 2048);
      native.putFile(lossless.id, 4096);
      native.putFile(std.id, 1050);
      native.putFile(qq.id, 4096);

      final h = _CacheHarness(store: store, native: native);
      await h.boot();

      expect(
        h.state.entries.keys,
        unorderedEquals(<String>[std.id, qq.id]),
        reason: '旧格式的酷狗高品/无损缓存可能是别的歌，必须作废；128 和其他音源不受影响',
      );
      expect(native.deletedKeys, containsAll(<String>['kugou_HI', 'kugou_SQ']));
      expect(native.files.keys, isNot(contains('kugou_HI')));
      expect(native.files.keys, isNot(contains('kugou_SQ')));

      // 作废后重新取流写进来的高品缓存带 rv，重启不会再被清。
      final fresh = _track('NEW');
      await h.controller.cachePlayback(
        track: fresh,
        url: const PlayUrl(url: 'https://cdn.test/new.mp3', bitrate: 320000),
        via: fresh,
      );
      await _waitFor(() => h.state.entries.containsKey(fresh.id));
      final saved = h.state.entries[fresh.id]!;
      expect(saved.resolveRev, kCacheResolveRev);
      expect(saved.toJson()['rv'], kCacheResolveRev);
      expect(CacheEntry.fromJson(saved.toJson())!.resolveRev, kCacheResolveRev);
    });

    test('索引损坏属于空库，残留原生文件会被清干净', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      await store.setString(kCacheIndexKey, 'not-json');
      native.putFile('kugou:old', 4096);

      final h = _CacheHarness(store: store, native: native);
      await h.boot();
      expect(h.state.available, isTrue);
      expect(h.state.entries, isEmpty);
      expect(h.state.error, isNull);
      expect(native.files, isEmpty);
      expect(native.deletedKeys, contains('kugou_old'));
    });

    test('原生内核不可用时给出中文提示，缓存与淘汰不报错', () async {
      final native = FakeCacheNative()
        ..available = false
        ..unavailableMessage = '这台设备还没接入离线缓存';
      final h = _CacheHarness(native: native);
      await h.boot();
      expect(h.state.ready, isTrue);
      expect(h.state.available, isFalse);
      expect(h.state.error, '这台设备还没接入离线缓存');

      final a = _track('A');
      await h.controller.cachePlayback(
        track: a,
        url: const PlayUrl(url: 'https://cdn.test/a.mp3'),
        via: a,
      );
      expect(native.cacheCalls, isEmpty);
      expect(h.state.entries, isEmpty);
      expect(await h.controller.clearAll(), isTrue);
      expect(await h.controller.prune(), 0);
    });

    test('缓存成功：写入音质/体积/来源、回填封面与索引，估算码率', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative()..onSize = ((url, key) => 4_000_000);
      final h = _CacheHarness(store: store, native: native);
      await h.boot();

      final t = _track('H1', cover: 'https://img.test/cover.jpg', seconds: 100);
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(
          url: 'https://cdn.test/song.m4a?token=1',
          format: 'flac',
          bitrate: 320000,
        ),
        via: t,
        resolverName: '测试解析',
      );

      final entry = h.state.entries[t.id]!;
      expect(entry.file, '/fake/audio/kugou_H1.m4a');
      expect(entry.size, 4_000_000);
      expect(entry.kbps, 320);
      expect(entry.qualityLabel, '高品');
      expect(entry.duration, 100);
      expect(entry.viaSource, 'kugou');
      expect(entry.viaRef, 'H1');
      expect(entry.viaResolver, '测试解析');
      expect(entry.bitrate, 320000);
      expect(h.state.progress, isEmpty);
      expect(h.state.totalBytes, 4_000_000);
      expect(h.state.count, 1);
      expect(native.cacheCalls, <String>[
        'kugou:H1|https://cdn.test/song.m4a?token=1',
      ]);
      expect(h.state.sortedEntries.single.id, t.id);

      await _waitFor(
        () => h.state.entries[t.id]?.hasCover == true,
        reason: '封面应在后台落盘并回填',
      );
      expect(h.state.entries[t.id]!.coverPath, '/fake/cover/kugou_H1.jpg');
      expect(native.coverCalls, <String>[
        'kugou:H1|https://img.test/cover.jpg',
      ]);
      final saved = jsonDecode((await store.getString(kCacheIndexKey))!);
      expect(saved[t.id]['coverPath'], '/fake/cover/kugou_H1.jpg');
      expect(saved[t.id]['kbps'], 320);
    });

    test('曲目缺时长时，缓存音质标签仍按已知码率兜底显示', () async {
      final native = FakeCacheNative()..onSize = ((url, key) => 7_368_840);
      final h = _CacheHarness(native: native);
      await h.boot();
      final t = Track(
        id: 'kugou:Hnodur',
        source: MusicSource.kugou,
        title: '아니 (Not)',
        artist: 'PUNCH',
        ref: 'Hnodur',
        quality: 'flac',
      );
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(
          url: 'https://cdn.test/nodur.mp3',
          format: 'mp3',
          bitrate: 320000,
        ),
        via: t,
        resolverName: '煎饼搜',
      );

      final entry = h.state.entries[t.id]!;
      expect(entry.kbps, isNull);
      expect(entry.bitrate, 320000);
      expect(entry.qualityLabel, '高品');
      expect(entry.qualityRank, 2);

      await h.controller.backfillDuration(t.id, 184);
      final filled = h.state.entries[t.id]!;
      expect(filled.duration, 184);
      expect(filled.kbps, 320);
      final saved = jsonDecode((await h.store.getString(kCacheIndexKey))!);
      expect(saved[t.id]['kbps'], 320);
      expect(saved[t.id]['duration'], 184);
    });

    test('封面下载失败不影响音频缓存，也不留下失败状态', () async {
      final native = FakeCacheNative();
      final h = _CacheHarness(native: native);
      await h.boot();
      final t = _track('H2', cover: 'https://bad-cover.test/x.jpg');
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/h2.mp3'),
        via: t,
      );
      await _waitFor(() => native.coverCalls.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(h.state.entries[t.id], isNotNull);
      expect(h.state.entries[t.id]!.hasCover, isFalse);
      expect(h.state.progress, isEmpty);
    });

    test('同源同解析器且码率不升直接跳过；更高版本用临时 key 重下转正；小差异丢弃', () async {
      final native = FakeCacheNative();
      native.onSize = (url, key) {
        if (url.contains('/hi/')) return 6_000_000;
        if (url.contains('/mid/')) return 6_100_000;
        if (url.contains('/mid2/')) return 6_500_000;
        return 3_000_000;
      };
      final h = _CacheHarness(native: native);
      await h.boot();
      final t = _track('H3', cover: 'https://img.test/c.jpg', seconds: 100);

      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/normal.mp3', bitrate: 128000),
        via: t,
        resolverName: '解析A',
      );
      expect(h.state.entries[t.id]!.size, 3_000_000);
      await _waitFor(() => h.state.entries[t.id]!.hasCover);
      final cover = h.state.entries[t.id]!.coverPath;

      // 同源同质量：不重复下载。
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/normal.mp3', bitrate: 128000),
        via: t,
        resolverName: '解析A',
      );
      expect(native.cacheCalls, hasLength(1));

      // 更高码率：用 id#up 临时 key 下载，成功后 promote 成正式 key。
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/hi/a.mp3', bitrate: 320000),
        via: t,
        resolverName: '解析A',
      );
      expect(native.cacheCalls.last, contains('kugou:H3#up|'));
      expect(h.state.entries[t.id]!.size, 6_000_000);
      expect(h.state.entries[t.id]!.bitrate, 320000);
      expect(h.state.entries[t.id]!.file, '/fake/audio/kugou_H3.m4a');
      expect(h.state.entries[t.id]!.coverPath, cover);
      expect(native.files.keys, <String>['kugou_H3']);
      expect(native.files['kugou_H3']!.size, 6_000_000);

      // 只大 1.7%（在 3% 容差内）：保留原来更大的好文件。
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/mid/a.mp3', bitrate: 999000),
        via: t,
        resolverName: '解析A',
      );
      expect(native.files['kugou_H3']!.size, 6_000_000);
      expect(native.files.containsKey('kugou_H3_up'), isFalse);
      expect(h.state.entries[t.id]!.bitrate, 320000);
      expect(h.state.progress, isEmpty);

      // 换了实际出声的来源/解析器：即使码率没变，只要文件明显更大也替换。
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/mid2/a.mp3', bitrate: 128000),
        via: t,
        resolverName: '解析B',
      );
      expect(h.state.entries[t.id]!.size, 6_500_000);
      expect(h.state.entries[t.id]!.viaResolver, '解析B');
      expect(h.state.entries[t.id]!.bitrate, 128000);
      expect(native.files.containsKey('kugou_H3_up'), isFalse);
      expect(h.state.progress, isEmpty);
    });

    test('升级没换到更好文件时记下偏好并持久化，换偏好会覆盖标记', () async {
      final native = FakeCacheNative()
        ..onSize = (url, key) =>
            url.contains('/slightly/') ? 5_100_000 : 5_000_000;
      final store = MemoryKeyValueStore();
      final h = _CacheHarness(native: native, store: store);
      await h.boot();
      final t = _track('H6');

      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/base.mp3', bitrate: 320000),
        via: t,
      );
      expect(h.state.entries[t.id]!.size, 5_000_000);
      expect(h.state.entries[t.id]!.upgradeSkippedFor, isNull);

      // 想升无损，但在线文件只大 2%（在容差内）：记下这次尝试。
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(
          url: 'https://cdn.test/slightly/a.mp3',
          bitrate: 999000,
        ),
        via: t,
        preference: AudioQualityPreference.lossless,
      );
      expect(h.state.entries[t.id]!.size, 5_000_000);
      expect(h.state.entries[t.id]!.upgradeSkippedFor, 'lossless');
      expect(native.files.containsKey('kugou_H6_up'), isFalse);
      expect(h.state.progress, isEmpty);
      final saved = jsonDecode((await store.getString(kCacheIndexKey))!);
      expect(saved[t.id]['upgradeSkippedFor'], 'lossless');

      // 换偏好后仍应重试（这里文件没变，还是保留原来的）。
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(
          url: 'https://cdn.test/slightly/a.mp3',
          bitrate: 999000,
        ),
        via: t,
        preference: AudioQualityPreference.high,
      );
      expect(
        native.cacheCalls.any((call) => call.contains('/slightly/')),
        isTrue,
      );
      expect(h.state.entries[t.id]!.upgradeSkippedFor, 'high');
    });

    test('在线回传同档文件：不重复下载，补写升级跳过标记', () async {
      final h = _CacheHarness();
      await h.boot();
      final t = _track('H8');

      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/std.mp3', bitrate: 128000),
        via: t,
      );
      await _waitFor(() => h.state.entries[t.id] != null);
      final callsBefore = h.native.cacheCalls.length;
      expect(h.state.entries[t.id]!.upgradeSkippedFor, isNull);

      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/std2.mp3', bitrate: 128000),
        via: t,
        preference: AudioQualityPreference.lossless,
      );

      expect(h.native.cacheCalls.length, callsBefore);
      expect(h.state.entries[t.id]!.bitrate, 128000);
      expect(h.state.entries[t.id]!.upgradeSkippedFor, 'lossless');
    });

    test('下载进度事件按曲目 id 展示，换源临时 key 归一到原曲目', () async {
      final native = FakeCacheNative()..onSize = ((url, key) => 2_000_000);
      final h = _CacheHarness(native: native);
      await h.boot();
      final t = _track('H4', seconds: 100);

      final gate = Completer<void>();
      native.gate = gate;
      final first = h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/a.mp3', bitrate: 128000),
        via: t,
      );
      await _waitFor(
        () =>
            h.state.progress[t.id]?.state == 'downloading' &&
            native.cacheCalls.isNotEmpty,
      );
      native.emitProgress(t.id, 50, 100);
      await _waitFor(() => h.state.progress[t.id]?.fraction == 0.5);
      gate.complete();
      await first;
      expect(h.state.progress, isEmpty);

      final upGate = Completer<void>();
      native.onSize = (url, key) => 4_000_000;
      native.gate = upGate;
      final upgrade = h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/up.mp3', bitrate: 999000),
        via: t,
      );
      await _waitFor(
        () =>
            native.cacheCalls.any((call) => call.startsWith('kugou:H4#up|')) &&
            h.state.progress[t.id]?.state == 'downloading',
      );
      native.emitProgress('kugou:H4#up', 25, 100);
      await _waitFor(() => h.state.progress[t.id]?.fraction == 0.25);
      upGate.complete();
      await upgrade;
      expect(h.state.progress, isEmpty);
      expect(h.state.entries[t.id]!.size, 4_000_000);
    });

    test('同时最多下载 2 首，其余排队等待', () async {
      final native = FakeCacheNative();
      final gate = Completer<void>();
      native.gate = gate;
      final h = _CacheHarness(native: native);
      await h.boot();

      final tracks = <Track>[_track('C1'), _track('C2'), _track('C3')];
      final futures = <Future<void>>[
        for (final t in tracks)
          h.controller.cachePlayback(
            track: t,
            url: PlayUrl(url: 'https://cdn.test/${t.ref}.mp3'),
            via: t,
          ),
      ];
      await _waitFor(
        () =>
            native.cacheCalls.length == 2 &&
            h.state.progress[tracks[2].id]?.state == 'queued',
        reason: '前 2 首应进入下载，第 3 首排队',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(native.cacheCalls, hasLength(2));
      expect(native.activeDownloads, 2);
      expect(native.maxConcurrent, 2);

      gate.complete();
      await Future.wait(futures);
      expect(h.state.entries, hasLength(3));
      expect(native.maxConcurrent, 2);
      expect(h.state.progress, isEmpty);
    });

    test('下载失败或空文件记录错误，可忽略错误后重试', () async {
      final native = FakeCacheNative();
      native.onFail = (url, key) => url.contains('/fail/');
      native.onSize = (url, key) => url.contains('/empty/') ? 0 : 123456;
      final h = _CacheHarness(native: native);
      await h.boot();
      final t1 = _track('E1');
      final t2 = _track('E2');

      await h.controller.cachePlayback(
        track: t1,
        url: const PlayUrl(url: 'https://cdn.test/fail/1.mp3'),
        via: t1,
      );
      expect(h.state.entries.containsKey(t1.id), isFalse);
      expect(h.state.progress[t1.id]!.isError, isTrue);
      expect(h.state.progress[t1.id]!.message, '模拟下载失败');
      expect(native.files, isEmpty);
      h.controller.dismissProgress(t1.id);
      expect(h.state.progress, isEmpty);

      // 重试成功。
      native.onFail = null;
      await h.controller.cachePlayback(
        track: t1,
        url: const PlayUrl(url: 'https://cdn.test/ok/1.mp3'),
        via: t1,
      );
      expect(h.state.entries[t1.id]!.size, 123456);

      await h.controller.cachePlayback(
        track: t2,
        url: const PlayUrl(url: 'https://cdn.test/empty/2.mp3'),
        via: t2,
      );
      expect(h.state.entries.containsKey(t2.id), isFalse);
      expect(h.state.progress[t2.id]!.message, '下载到的文件是空的');
    });

    test('容量超限淘汰：非账号喜欢优先、最久没听先走；喜欢里也按最久没听淘汰', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      final a = _track('A');
      final b = _track('B');
      final c = _track('C');
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          a.id: _entry(a, size: 1000000, atime: 100).toJson(),
          b.id: _entry(b, size: 1000000, atime: 50).toJson(),
          c.id: _entry(c, size: 1000000, atime: 200).toJson(),
        }),
      );
      native.putFile(a.id, 1000000);
      native.putFile(b.id, 1000000);
      native.putFile(c.id, 1000000);

      final h = _CacheHarness(
        store: store,
        native: native,
        limit: 2500000,
        likedTracks: <Track>[a],
      );
      await h.boot();
      await _waitFor(
        () => h.state.entries.length == 2 && native.files.length == 2,
        reason: '应淘汰 1 首到上限内',
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      // 虽然 A 最旧，但它是账号喜欢；淘汰最久没听的非喜欢 B。
      expect(h.state.entries.keys.toSet(), <String>{a.id, c.id});
      expect(native.files.keys.toSet(), <String>{
        _safeName(a.id),
        _safeName(c.id),
      });

      final store2 = MemoryKeyValueStore();
      final native2 = FakeCacheNative();
      await store2.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          a.id: _entry(a, size: 1000000, atime: 100).toJson(),
          b.id: _entry(b, size: 1000000, atime: 200).toJson(),
          c.id: _entry(c, size: 1000000, atime: 300).toJson(),
        }),
      );
      native2.putFile(a.id, 1000000);
      native2.putFile(b.id, 1000000);
      native2.putFile(c.id, 1000000);
      final h2 = _CacheHarness(
        store: store2,
        native: native2,
        limit: 1500000,
        likedTracks: <Track>[a, b],
      );
      await h2.boot();
      await _waitFor(
        () => h2.state.entries.length == 1 && native2.files.length == 1,
        reason: '喜欢也超上限时继续淘汰最久的喜欢',
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      // C 非喜欢先走；仍超上限，再淘汰喜欢里最久没听的 A，只剩 B。
      expect(h2.state.entries.keys, <String>[b.id]);
      expect(native2.files.keys, <String>[_safeName(b.id)]);
    });

    test('调低自动缓存上限会立刻淘汰超额自动缓存，已下载不受影响', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      final a = _track('A');
      final b = _track('B');
      final c = _track('C');
      final d = _track('D');
      const halfGb = 512 * 1024 * 1024;
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          a.id: _entry(a, size: halfGb, atime: 100).toJson(),
          b.id: _entry(b, size: halfGb, atime: 200).toJson(),
          c.id: _entry(c, size: halfGb, atime: 300).toJson(),
          d.id: _entry(d, size: halfGb, atime: 50, downloaded: true).toJson(),
        }),
      );
      for (final track in <Track>[a, b, c, d]) {
        native.putFile(track.id, halfGb);
      }

      final h = _CacheHarness(store: store, native: native);
      await h.boot();
      expect(h.state.entries.length, 4);
      expect(
        h.container.read(cacheLimitBytesProvider),
        kDefaultCacheLimitBytes,
      );

      h.container
          .read(appSettingsProvider.notifier)
          .setCacheLimitBytes(1 * 1024 * 1024 * 1024);
      await _waitFor(
        () => h.state.entries.length == 3 && native.files.length == 3,
        reason: '调低上限后应淘汰最旧的自动缓存',
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(h.state.entries.keys.toSet(), <String>{b.id, c.id, d.id});
      expect(native.files.containsKey(_safeName(a.id)), isFalse);
      expect(native.files.containsKey(_safeName(d.id)), isTrue);
      expect(h.state.entries[d.id]!.downloaded, isTrue);
    });

    test('冷启动淘汰先用本机账号喜欢缓存兜底，不误删还在加载的喜欢曲', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      final a = _track('A');
      final b = _track('B');
      final c = _track('C');
      await store.setString(
        kCloudLikedCacheKey,
        jsonEncode(<String, Object?>{
          'userid': 'u1',
          'at': 1,
          'tracks': <Object?>[a.toJson()],
        }),
      );
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          a.id: _entry(a, size: 1000000, atime: 100).toJson(),
          b.id: _entry(b, size: 1000000, atime: 50).toJson(),
          c.id: _entry(c, size: 1000000, atime: 200).toJson(),
        }),
      );
      native.putFile(a.id, 1000000);
      native.putFile(b.id, 1000000);
      native.putFile(c.id, 1000000);

      final h = _CacheHarness(
        store: store,
        native: native,
        limit: 2500000,
        realCloud: true,
      );
      await h.boot();
      await _waitFor(
        () => h.state.entries.length == 2 && native.files.length == 2,
        reason: '应淘汰 1 首到上限内',
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(h.state.entries.keys.toSet(), <String>{a.id, c.id});
      expect(native.files.containsKey(_safeName(a.id)), isTrue);
      expect(native.files.containsKey(_safeName(b.id)), isFalse);
    });

    test('离线歌词先暂存后随缓存落盘，更新歌词、touch、remove 与索引同步', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative()..onSize = ((url, key) => 123456);
      final h = _CacheHarness(store: store, native: native);
      await h.boot();
      final t = _track('H5', seconds: 100);

      h.controller.cacheLyric(t.id, '[00:00.00]预存歌词');
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/h5.mp3'),
        via: t,
      );
      expect(h.state.entries[t.id]!.lrc, '[00:00.00]预存歌词');
      expect(h.state.entries[t.id]!.lyricV, 2);

      h.controller.cacheLyric(t.id, '[00:00.00]新歌词');
      expect(h.state.entries[t.id]!.lrc, '[00:00.00]新歌词');
      await Future<void>.delayed(Duration.zero);
      final saved = jsonDecode((await store.getString(kCacheIndexKey))!);
      expect(saved[t.id]['lrc'], '[00:00.00]新歌词');

      final before = h.state.entries[t.id]!.atime;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      h.controller.touch(t.id);
      expect(h.state.entries[t.id]!.atime, greaterThanOrEqualTo(before));
      await Future<void>.delayed(Duration.zero);
      expect(
        (jsonDecode((await store.getString(kCacheIndexKey))!)
            as Map)[t.id]['atime'],
        h.state.entries[t.id]!.atime,
      );

      await h.controller.remove(t.id);
      expect(h.state.entries, isEmpty);
      expect(h.state.totalBytes, 0);
      expect(native.files, isEmpty);
      expect(native.deletedKeys, contains(_safeName(t.id)));
      expect(jsonDecode((await store.getString(kCacheIndexKey))!), isEmpty);
    });

    test('歌词格式随离线缓存落盘，更新歌词时同步更新格式，旧缓存无格式仍可读取', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative()..onSize = ((url, key) => 123456);
      final h = _CacheHarness(store: store, native: native);
      await h.boot();
      final t = _track('H5F', seconds: 100);
      const yrc = '[0,1000](0,500,0)你(500,500,0)好';
      const lrc = '[00:01.00]整行歌词';

      h.controller.cacheLyric(t.id, yrc, format: 'YRC');
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/h5f.mp3'),
        via: t,
      );
      expect(h.state.entries[t.id]!.lrc, yrc);
      expect(h.state.entries[t.id]!.lyricFormat, 'yrc');
      await Future<void>.delayed(Duration.zero);
      var saved = jsonDecode((await store.getString(kCacheIndexKey))!);
      expect(saved[t.id]['lyricFormat'], 'yrc');

      h.controller.cacheLyric(t.id, lrc, format: 'lrc');
      expect(h.state.entries[t.id]!.lrc, lrc);
      expect(h.state.entries[t.id]!.lyricFormat, 'lrc');
      await Future<void>.delayed(Duration.zero);
      saved = jsonDecode((await store.getString(kCacheIndexKey))!);
      expect(saved[t.id]['lyricFormat'], 'lrc');

      final legacy = CacheEntry.fromJson(<String, Object?>{
        'id': t.id,
        'track': t.toJson(),
        'file': '/fake/audio/kugou_H5F.m4a',
        'size': 1000,
        'addedAt': 1,
        'atime': 2,
        'via': 'kugou',
        'lrc': yrc,
        'lyricV': 2,
      });
      expect(legacy?.lyricFormat, isNull);
      expect(legacy?.lrc, yrc);
    });

    test('清空缓存：原生失败保留条目并提示；成功后清空；空库直接返回成功', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      final h = _CacheHarness(store: store, native: native);
      await h.boot();
      final t = _track('H6');
      await h.controller.cachePlayback(
        track: t,
        url: const PlayUrl(url: 'https://cdn.test/h6.mp3'),
        via: t,
      );
      expect(h.state.entries, hasLength(1));

      native.clearError = '存储忙，稍后再试';
      expect(await h.controller.clearAll(), isFalse);
      expect(h.state.error, '存储忙，稍后再试');
      expect(h.state.entries, hasLength(1));
      expect(native.cleared, isFalse);

      native.clearError = null;
      expect(await h.controller.clearAll(), isTrue);
      expect(h.state.entries, isEmpty);
      expect(h.state.error, isNull);
      expect(native.files, isEmpty);
      expect(native.cleared, isTrue);
      expect(jsonDecode((await store.getString(kCacheIndexKey))!), isEmpty);

      native.cleared = false;
      expect(await h.controller.clearAll(), isTrue);
      expect(native.cleared, isFalse);
    });
  });

  group('下载保留与自动缓存分离', () {
    test('模型持久化 downloaded 标记，copyWith 保留并分离统计', () {
      final track = _track('MODEL', title: '模型歌');
      final auto = _entry(track, size: 1000000);
      expect(auto.downloaded, isFalse);
      expect(auto.toJson().containsKey('downloaded'), isFalse);
      final downloaded = auto.copyWith(downloaded: true);
      expect(downloaded.downloaded, isTrue);
      expect(downloaded.toJson()['downloaded'], isTrue);
      final round = CacheEntry.fromJson(downloaded.toJson())!;
      expect(round.downloaded, isTrue);
      expect(round.copyWith(size: 2000000).downloaded, isTrue);
      final state = CacheState(
        entries: <String, CacheEntry>{
          track.id: downloaded,
          'kugou:other': _entry(_track('OTHER'), size: 500000),
        },
      );
      expect(state.count, 2);
      expect(state.downloadedCount, 1);
      expect(state.downloadedBytes, 1000000);
      expect(state.autoCacheCount, 1);
      expect(state.autoCacheBytes, 500000);
      expect(state.totalBytes, 1500000);
    });

    test('音质判定：未知码率视为够用，按码率档位比较偏好', () {
      final track = _track('Q');
      final unknown = _entry(track, bitrate: null);
      expect(unknown.meetsPreference(AudioQualityPreference.lossless), isTrue);
      final standard = _entry(track, bitrate: 128000);
      expect(standard.meetsPreference(AudioQualityPreference.standard), isTrue);
      expect(standard.meetsPreference(AudioQualityPreference.high), isFalse);
      expect(
        standard.meetsPreference(AudioQualityPreference.lossless),
        isFalse,
      );
      final lossless = _entry(track, bitrate: 999000);
      expect(lossless.meetsPreference(AudioQualityPreference.lossless), isTrue);
    });

    test('markDownloaded 复用已有自动缓存不重复下载，并持久化保留标记', () async {
      final h = _CacheHarness();
      await h.boot();
      final track = _track('DL1', title: '下载歌曲');
      await h.controller.cachePlayback(
        track: track,
        url: const PlayUrl(url: 'https://cdn.test/dl1.mp3'),
        via: track,
      );
      await _waitFor(() => h.state.entries[track.id] != null);
      expect(h.state.entries[track.id]!.downloaded, isFalse);
      final callsBefore = h.native.cacheCalls.length;

      final promoted = await h.controller.markDownloaded(track.id);
      expect(promoted?.downloaded, isTrue);
      expect(h.native.cacheCalls.length, callsBefore);
      expect(h.state.downloadedCount, 1);
      expect(h.state.downloadedBytes, 1024 * 1024);
      expect(h.state.autoCacheCount, 0);
      expect(h.state.autoCacheBytes, 0);
      expect(h.state.progress, isEmpty);
      final saved = jsonDecode(
        (await h.store.getString(kCacheIndexKey))!,
      ) as Map<String, dynamic>;
      expect(saved[track.id]['downloaded'], isTrue);

      final again = await h.controller.markDownloaded(track.id);
      expect(again?.downloaded, isTrue);
      expect(h.native.cacheCalls.length, callsBefore);
      expect(await h.controller.markDownloaded('kugou:missing'), isNull);
    });

    test('容量淘汰只统计自动缓存：已下载不占上限也永不被淘汰', () async {
      final h = _CacheHarness(limit: 1500 * 1000);
      await h.boot();
      final downloaded = _track('DL', title: '已下载');
      final autoOld = _track('A1', title: '自动老');
      final autoNew = _track('A2', title: '自动新');
      await h.controller.cachePlayback(
        track: downloaded,
        url: const PlayUrl(url: 'https://cdn.test/dl.mp3'),
        via: downloaded,
      );
      await _waitFor(() => h.state.entries[downloaded.id] != null);
      await h.controller.markDownloaded(downloaded.id);
      await h.controller.cachePlayback(
        track: autoOld,
        url: const PlayUrl(url: 'https://cdn.test/a1.mp3'),
        via: autoOld,
      );
      await _waitFor(() => h.state.entries[autoOld.id] != null);
      // 已下载 1MB + 自动 1MB 已超过 1.5MB 上限，但自动缓存本身没超，不能淘汰任何条目。
      expect(
        h.state.entries.keys,
        containsAll(<String>[downloaded.id, autoOld.id]),
      );
      expect(h.state.totalBytes, 2 * 1024 * 1024);

      await h.controller.cachePlayback(
        track: autoNew,
        url: const PlayUrl(url: 'https://cdn.test/a2.mp3'),
        via: autoNew,
      );
      await _waitFor(
        () =>
            h.state.entries.containsKey(autoNew.id) &&
            !h.state.entries.containsKey(autoOld.id),
        reason: '自动缓存超过上限应淘汰最久未听的自动缓存，保留已下载',
      );
      expect(
        h.state.entries.keys,
        containsAll(<String>[downloaded.id, autoNew.id]),
      );
      expect(h.state.entries[downloaded.id]!.downloaded, isTrue);
      expect(h.state.autoCacheCount, 1);
      expect(h.state.autoCacheBytes, 1024 * 1024);
      expect(h.native.files.keys, contains(h.native.safeName(downloaded.id)));
      expect(
        h.native.files.keys,
        isNot(contains(h.native.safeName(autoOld.id))),
      );
      expect(h.native.files.keys, contains(h.native.safeName(autoNew.id)));
    });

    test('清空自动缓存保留已下载：原生带保留列表并支持失败回滚', () async {
      final h = _CacheHarness();
      await h.boot();
      final downloaded = _track('KEEP', title: '保留歌');
      final auto = _track('AUTO', title: '自动歌');
      await h.controller.cachePlayback(
        track: downloaded,
        url: const PlayUrl(url: 'https://cdn.test/keep.mp3'),
        via: downloaded,
      );
      await _waitFor(() => h.state.entries[downloaded.id] != null);
      await h.controller.markDownloaded(downloaded.id);
      await h.controller.cachePlayback(
        track: auto,
        url: const PlayUrl(url: 'https://cdn.test/auto.mp3'),
        via: auto,
      );
      await _waitFor(() => h.state.entries[auto.id] != null);
      expect(h.state.downloadedCount, 1);
      expect(h.state.autoCacheCount, 1);

      h.native.clearError = '存储忙，稍后再试';
      expect(await h.controller.clearAutoCache(), isFalse);
      expect(h.state.error, '存储忙，稍后再试');
      expect(h.state.entries, hasLength(2));
      expect(h.state.entries[downloaded.id]!.downloaded, isTrue);
      expect(h.native.cleared, isFalse);

      h.native.clearError = null;
      expect(await h.controller.clearAutoCache(), isTrue);
      expect(h.state.entries.keys, <String>[downloaded.id]);
      expect(h.state.entries[downloaded.id]!.downloaded, isTrue);
      expect(h.state.downloadedCount, 1);
      expect(h.state.autoCacheCount, 0);
      expect(h.state.progress, isEmpty);
      expect(h.native.clearKeepCalls.last, <String>[downloaded.id]);
      expect(h.native.files.keys, <String>[h.native.safeName(downloaded.id)]);
      final saved = jsonDecode(
        (await h.store.getString(kCacheIndexKey))!,
      ) as Map<String, dynamic>;
      expect(saved.keys, <String>[downloaded.id]);
      expect(saved[downloaded.id]['downloaded'], isTrue);

      final calls = h.native.clearKeepCalls.length;
      expect(await h.controller.clearAutoCache(), isTrue);
      expect(h.native.clearKeepCalls.length, calls);
    });

    test('清空自动缓存时正在进行的自动下载完成后不会写回条目', () async {
      final h = _CacheHarness();
      await h.boot();
      final track = _track('RACE', title: '在途歌');
      final gate = Completer<void>();
      h.native.gate = gate;
      final pending = h.controller.cachePlayback(
        track: track,
        url: const PlayUrl(url: 'https://cdn.test/race.mp3'),
        via: track,
      );
      await _waitFor(
        () => h.state.progress[track.id]?.state == 'downloading',
        reason: '应进入下载中',
      );
      expect(await h.controller.clearAutoCache(), isTrue);
      gate.complete();
      await pending;
      expect(h.state.entries.containsKey(track.id), isFalse);
      expect(h.state.progress[track.id]?.isActive ?? false, isFalse);
      expect(h.native.files.keys, isNot(contains(h.native.safeName(track.id))));
    });

    test('已下载歌曲换源升级缓存后仍保持已下载，且不参与自动淘汰', () async {
      final h = _CacheHarness(limit: 500 * 1000);
      await h.boot();
      final track = _track('UP', title: '升级歌');
      h.native.onSize = (url, key) =>
          url.contains('lossless') ? 3000 * 1000 : 100 * 1000;
      await h.controller.cachePlayback(
        track: track,
        url: const PlayUrl(url: 'https://cdn.test/std.mp3', bitrate: 128000),
        via: track,
      );
      await _waitFor(() => h.state.entries[track.id] != null);
      await h.controller.markDownloaded(track.id);
      await h.controller.cachePlayback(
        track: track,
        url: const PlayUrl(
          url: 'https://cdn.test/lossless.flac',
          bitrate: 999000,
        ),
        via: track,
        preference: AudioQualityPreference.lossless,
      );
      await _waitFor(
        () => h.state.entries[track.id]?.bitrate == 999000,
        reason: '换源升级应替换缓存文件',
      );
      final entry = h.state.entries[track.id]!;
      expect(entry.downloaded, isTrue);
      expect(entry.size, 3000 * 1000);
      expect(entry.bitrate, 999000);
      expect(h.state.downloadedCount, 1);
      expect(h.state.downloadedBytes, 3000 * 1000);
      expect(h.state.autoCacheCount, 0);
      expect(h.state.entries.containsKey(track.id), isTrue);
    });
  });

  group('播放器接入离线缓存', () {
    test('在线播放成功后自动缓存音频与歌词、写入最近播放', () async {
      final native = FakeCacheNative()..onSize = ((url, key) => 6543210);
      final h = _PlayerCacheHarness(native: native);
      await h.boot();

      await h.controller.playTrack(kTrackA);
      expect(h.state.status, PlaybackStatus.playing);
      expect(h.engine.loads.single.url, 'https://example.test/hashA.mp3');

      await _waitFor(
        () =>
            h.cache.entries[kTrackA.id] != null &&
            (h.cache.entries[kTrackA.id]!.lrc ?? '').isNotEmpty &&
            h.library.recents.isNotEmpty,
        reason: '播放后应自动缓存音频和歌词并记录最近播放',
      );
      final entry = h.cache.entries[kTrackA.id]!;
      expect(entry.size, 6543210);
      expect(entry.viaSource, 'kugou');
      expect(entry.viaResolver, isNull);
      expect(entry.lrc, contains('<0,500,0>还'));
      expect(entry.lyricV, 2);
      expect(
        native.cacheCalls.single,
        contains('kugou:hashA|https://example.test/hashA.mp3'),
      );
      expect(h.library.recents.first.id, kTrackA.id);
    });

    test('已缓存曲目离线起播：本地 file://、离线封面、内置歌词且不请求在线取流', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 2000000);
      final entry = _entry(
        kTrackA,
        size: 2000000,
        atime: 100,
        lrc: '[00:00.00]离线第一句\n[00:05.00]离线第二句',
        coverPath: '/fake/cover/kugou_hashA.jpg',
        file: '/fake/audio/kugou_hashA.m4a',
        viaResolver: '测试',
        kbps: 900,
        bitrate: 999000,
      );
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{kTrackA.id: entry.toJson()}),
      );

      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            return const PlayUrl(url: 'https://should-not.test/a.mp3');
          };
        },
      );
      await h.boot();
      h.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.lossless);
      await h.controller.playTrack(kTrackA);

      expect(resolves, 0);
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
      expect(h.engine.loads.single.cover, '/fake/cover/kugou_hashA.jpg');
      expect(h.state.status, PlaybackStatus.playing);
      expect(h.state.resolverName, '离线缓存');
      expect(h.state.resolveNote, '离线缓存 · 无损');
      expect(h.state.lyricStatus, LyricLoadStatus.ready);
      expect(h.state.lyric.lines.map((line) => line.text), <String>[
        '离线第一句',
        '离线第二句',
      ]);
      expect(h.engine.lyricCues.last, hasLength(2));
      expect(h.library.recents.first.id, kTrackA.id);
      expect(h.cache.entries[kTrackA.id]!.atime, greaterThan(100));
    });

    test('搜索音质与单曲指定播命中缓存时按生效档位判定，不把全局档位写回播放状态', () async {
      for (final pinned in <AudioQualityPreference?>[
        null,
        AudioQualityPreference.high,
      ]) {
        final store = MemoryKeyValueStore();
        final native = FakeCacheNative();
        native.putFile(kTrackA.id, 2000000);
        final entry = _entry(
          kTrackA,
          size: 2000000,
          atime: 100,
          file: '/fake/audio/kugou_hashA.mp3',
          kbps: 320,
          bitrate: 320000,
        );
        await store.setString(
          kCacheIndexKey,
          jsonEncode(<String, Object?>{kTrackA.id: entry.toJson()}),
        );
        var resolves = 0;
        final h = _PlayerCacheHarness(
          store: store,
          native: native,
          configure: (kugou) {
            kugou.onResolve = (track) async {
              resolves++;
              return const PlayUrl(url: 'https://should-not.test/a.mp3');
            };
          },
        );
        await h.boot();
        final settings = h.container.read(appSettingsProvider.notifier);
        settings.setQualityPreference(AudioQualityPreference.lossless);
        settings.setSearchAuditionQuality(AudioQualityPreference.standard);
        await h.controller.playTrack(
          kTrackA,
          queue: <Track>[kTrackA],
          origin: 'search',
          setPin: pinned != null,
          pinQuality: pinned,
        );

        expect(resolves, 0, reason: '缓存已满足生效档位，不应在线取流');
        expect(
          h.engine.loads.single.url,
          startsWith('file:///fake/audio/kugou_hashA'),
        );
        expect(
          h.state.playbackPreference,
          pinned ?? AudioQualityPreference.standard,
        );
        expect(
          h.state.qualityOrigin,
          pinned != null
              ? PlaybackQualityOrigin.pinned
              : PlaybackQualityOrigin.searchAudition,
        );
        expect(h.state.resolveNote, '离线缓存 · 高品');
      }
    });

    test('离线缓存按记录的歌词格式解析逐字，旧缓存缺格式仍自动识别', () async {
      const yrc = '[1000,1500](1000,500,0)你(1500,500,0)好';
      const qrc = '[1000,1500]你(1000,500)好(1500,500)';
      for (final item in <({String? format, String raw, String family})>[
        (format: 'yrc', raw: yrc, family: 'yrc'),
        (format: null, raw: qrc, family: 'qrc'),
      ]) {
        final store = MemoryKeyValueStore();
        final native = FakeCacheNative();
        native.putFile(kTrackA.id, 2000000);
        await store.setString(
          kCacheIndexKey,
          jsonEncode(<String, Object?>{
            kTrackA.id: _entry(
              kTrackA,
              size: 2000000,
              atime: 100,
              lrc: item.raw,
              lyricFormat: item.format,
              file: '/fake/audio/kugou_hashA.m4a',
              kbps: 320,
              bitrate: 320000,
            ).toJson(),
          }),
        );
        final h = _PlayerCacheHarness(store: store, native: native);
        await h.boot();
        await h.controller.playTrack(kTrackA);
        expect(h.state.lyricStatus, LyricLoadStatus.ready, reason: item.family);
        expect(h.state.lyric.wordLevel, isTrue, reason: item.family);
        expect(h.state.lyric.lines.single.text, '你好', reason: item.family);
        expect(
          h.state.lyric.lines.single.words,
          hasLength(2),
          reason: item.family,
        );
      }
    });

    test('离线条目没有歌词时仍离线起播，并在线补歌词写回缓存', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1024);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            kbps: 900,
            bitrate: 999000,
          ).toJson(),
        }),
      );

      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            return const PlayUrl(url: 'https://should-not.test/a.mp3');
          };
        },
      );
      await h.boot();
      await h.controller.playTrack(kTrackA);
      expect(resolves, 0);
      expect(h.engine.loads.single.url, startsWith('file://'));
      expect(h.state.resolverName, '离线缓存');

      await _waitFor(
        () =>
            (h.cache.entries[kTrackA.id]?.lrc ?? '').isNotEmpty &&
            h.state.lyricStatus == LyricLoadStatus.ready,
        reason: '离线曲目应从网络补歌词并写回缓存',
      );
      expect(h.cache.entries[kTrackA.id]!.lrc, contains('<0,500,0>还'));
      expect(h.state.lyric.lines, hasLength(2));
    });

    test('无损优先遇到标准缓存：先本地秒播，后台升级成功后替换缓存供下次播放', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1000000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            kbps: 128,
            bitrate: 128000,
          ).toJson(),
        }),
      );
      final gate = Completer<PlayUrl>();
      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) {
            resolves++;
            return gate.future;
          };
        },
      );
      await h.boot();
      h.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.lossless);

      // 在线升级还在等网络，本次播放不应被阻塞：先用本地文件起播。
      await h.controller.playTrack(kTrackA);
      expect(resolves, 1);
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
      expect(h.state.status, PlaybackStatus.playing);
      expect(h.state.resolverName, '离线缓存');
      expect(h.state.playbackBitrate, 128000);

      gate.complete(
        const PlayUrl(
          url: 'https://example.test/lossless-a.flac',
          format: 'flac',
          bitrate: 999000,
        ),
      );
      await _waitFor(
        () => h.cache.entries[kTrackA.id]?.bitrate == 999000,
        reason: '后台升级拿到无损后应替换缓存，供下次播放使用',
      );
      // 当前播放仍是本地文件，不会被后台升级打断。
      expect(h.engine.loads.length, 1);
      expect(h.state.resolverName, '离线缓存');
    });

    test('已记下升级无改善的标准缓存：无损起播直接播本地，不再反复在线取流', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1000000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            size: 1000000,
            kbps: 128,
            bitrate: 128000,
          ).copyWith(upgradeSkippedFor: 'lossless').toJson(),
        }),
      );
      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            return const PlayUrl(
              url: 'https://example.test/should-not-resolve.flac',
              format: 'flac',
              bitrate: 999000,
            );
          };
        },
      );
      await h.boot();
      h.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.lossless);
      await h.controller.playTrack(kTrackA);

      expect(resolves, 0);
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
      expect(h.state.status, PlaybackStatus.playing);
    });

    test('已下载保留的标准缓存：无损偏好先本地播放，后台升级后替换缓存且保持已下载', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1000000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            kbps: 128,
            bitrate: 128000,
            downloaded: true,
          ).toJson(),
        }),
      );
      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            return const PlayUrl(
              url: 'https://example.test/upgraded.flac',
              format: 'flac',
              bitrate: 999000,
            );
          };
        },
      );
      await h.boot();
      h.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.lossless);

      await h.controller.playTrack(kTrackA);
      await _waitFor(
        () => h.cache.entries[kTrackA.id]?.bitrate == 999000,
        reason: '已下载的低档缓存也应按偏好后台升级',
      );

      expect(resolves, 1);
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
      expect(h.state.status, PlaybackStatus.playing);
      expect(h.state.resolverName, '离线缓存');
      expect(h.cache.entries[kTrackA.id]!.downloaded, isTrue);
    });

    test('后台升级使用专用长宽限：不被普通 6 秒低品宽限提前截断', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1000000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            kbps: 128,
            bitrate: 128000,
          ).toJson(),
        }),
      );
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        // 普通播放的低品宽限故意设得很短；后台升级应走自己的长宽限。
        lowFallbackGrace: const Duration(milliseconds: 100),
        backgroundUpgradeGrace: const Duration(milliseconds: 700),
        resolvers: <CommunityResolver>[
          _DelayedResolver(
            name: '慢补源',
            delay: const Duration(milliseconds: 260),
            url: const PlayUrl(
              url: 'https://example.test/slow-320.mp3',
              format: 'mp3',
              bitrate: 320000,
            ),
          ),
        ],
        configure: (kugou) {
          kugou.onResolve = (track) async => const PlayUrl(
            url: 'https://example.test/official-128.mp3',
            format: 'mp3',
            bitrate: 128000,
          );
        },
      );
      await h.boot();
      h.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.high);

      await h.controller.playTrack(kTrackA);
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
      expect(h.state.status, PlaybackStatus.playing);
      await _waitFor(
        () => h.cache.entries[kTrackA.id]?.bitrate == 320000,
        reason: '后台升级长宽限内等到的 320K 应替换 128K 缓存',
      );
      expect(
        h.cache.entries[kTrackA.id]!.isUpgradeSkippedRecently(
          AudioQualityPreference.high,
        ),
        isFalse,
      );
      expect(h.engine.loads.length, 1, reason: '后台升级不应打断当前本地播放');
    });

    test('后台升级只返回同档：保留本地缓存并记下跳过 TTL，第二次播放不再取流', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1000000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            kbps: 128,
            bitrate: 128000,
          ).toJson(),
        }),
      );
      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            return const PlayUrl(
              url: 'https://example.test/std-same.mp3',
              format: 'mp3',
              bitrate: 128000,
            );
          };
        },
      );
      await h.boot();
      h.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.lossless);

      await h.controller.playTrack(kTrackA);
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
      expect(h.state.status, PlaybackStatus.playing);
      await _waitFor(
        () => h.cache.entries[kTrackA.id]?.upgradeSkippedFor == 'lossless',
        reason: '后台返回同档时应写入升级跳过标记',
      );
      expect(native.cacheCalls, isEmpty);
      expect(h.cache.entries[kTrackA.id]!.bitrate, 128000);

      await h.controller.playTrack(kTrackA);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(resolves, 1);
      expect(h.engine.loads.last.url, 'file:///fake/audio/kugou_hashA.m4a');
    });

    test('下一首预取也走专用长宽限：不被普通 100ms 低品宽限截断拿到 320K', () async {
      final h = _PlayerCacheHarness(
        store: MemoryKeyValueStore(),
        native: FakeCacheNative(),
        lowFallbackGrace: const Duration(milliseconds: 100),
        nextTrackPrefetchGrace: const Duration(milliseconds: 700),
        resolvers: <CommunityResolver>[
          _DelayedResolver(
            name: '慢补源',
            delay: const Duration(milliseconds: 260),
            url: const PlayUrl(
              url: 'https://example.test/prefetch-320.mp3',
              format: 'mp3',
              bitrate: 320000,
            ),
          ),
        ],
        configure: (kugou) {
          kugou.onResolve = (track) async => const PlayUrl(
            url: 'https://example.test/official-128.mp3',
            format: 'mp3',
            bitrate: 128000,
          );
        },
      );
      await h.boot();
      h.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.high);
      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB],
        index: 0,
      );
      expect(
        h.engine.loads.single.url,
        'https://example.test/official-128.mp3',
      );

      // 剩余 23 秒触发预取下一首。
      h.engine.emit(
        const EngineTimeEvent(position: 200, duration: 223, playing: true),
      );
      await Future<void>.delayed(const Duration(milliseconds: 420));
      h.engine.emit(const EngineEndedEvent());
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(h.state.track, kTrackB);
      expect(h.state.status, PlaybackStatus.playing);
      expect(
        h.engine.loads.last.url,
        'https://example.test/prefetch-320.mp3',
        reason: '预取长宽限内等到的 320K 应被切歌直接复用',
      );
    });

    test('后台升级失败不写跳过标记：本地继续播，第二次播放会重新尝试升级', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1000000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            kbps: 128,
            bitrate: 128000,
          ).toJson(),
        }),
      );
      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            throw const SourceException('网络超时');
          };
        },
      );
      await h.boot();
      h.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.lossless);

      await h.controller.playTrack(kTrackA);
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
      expect(h.state.status, PlaybackStatus.playing);
      await _waitFor(() => resolves == 1);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(h.cache.entries[kTrackA.id]!.upgradeSkippedFor, isNull);

      await h.controller.playTrack(kTrackA);
      await _waitFor(() => resolves == 2, reason: '失败不算无改善，下次播放应再次尝试后台升级');
      expect(h.state.status, PlaybackStatus.playing);
    });

    test('缓存断点恢复后点播放：本地加载也带断点起播位置', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1000000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            kbps: 128,
            bitrate: 128000,
            downloaded: true,
          ).toJson(),
        }),
      );
      await store.setString(
        'kesong.player.session.v1',
        jsonEncode(<String, Object?>{
          'track': kTrackA.toJson(),
          'queue': <Object?>[kTrackA.toJson()],
          'index': 0,
          'position': 42.0,
          'rate': 1.0,
          'mode': 'order',
        }),
      );
      final h = _PlayerCacheHarness(store: store, native: native);
      await h.boot();
      expect(h.state.track, kTrackA);
      expect(h.state.status, PlaybackStatus.idle);

      await h.controller.toggle();
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
      expect(h.engine.loads.single.startAt, 42);
      expect(h.engine.seeks, <double>[42]);
      expect(h.state.status, PlaybackStatus.playing);
    });

    test('缓存文件损坏或丢失时自动删掉坏条目并回退在线播放', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative()
        ..onFail = ((url, key) => true); // 回退在线后自动重缓存也失败，方便断言条目被删。
      native.putFile(kTrackA.id, 1024);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            file: '/fake/audio/kugou_hashA.m4a',
            lrc: '[00:00.00]坏条目的歌词',
            kbps: 900,
            bitrate: 999000,
          ).toJson(),
        }),
      );

      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            return const PlayUrl(
              url: 'https://example.test/online-a.mp3',
              bitrate: 320000,
            );
          };
        },
      );
      await h.boot();
      h.engine.loadErrorFor = (request) =>
          request.url.startsWith('file://') ? '本地缓存文件损坏' : null;
      await h.controller.playTrack(kTrackA);

      expect(resolves, 1);
      expect(h.engine.loads.map((request) => request.url), <String>[
        'file:///fake/audio/kugou_hashA.m4a',
        'https://example.test/online-a.mp3',
      ]);
      expect(h.state.status, PlaybackStatus.playing);
      expect(h.state.resolverName, isNot('离线缓存'));
      await _waitFor(
        () =>
            h.cache.entries[kTrackA.id] == null && native.cacheCalls.isNotEmpty,
        reason: '坏缓存应被移除并尝试重缓存',
      );
      expect(native.files.containsKey(_safeName(kTrackA.id)), isFalse);
      expect(native.deletedKeys, contains(_safeName(kTrackA.id)));
      expect(h.cache.progress[kTrackA.id]?.isError, isTrue);
    });
  });

  test('旧缓存目录路径迁移：音频与封面绝对路径同步改写', () {
    expect(
      migrateLegacyCachePath('/data/user/0/app/files/moe-audio/kugou_1.mp3'),
      '/data/user/0/app/files/kesong-audio/kugou_1.mp3',
    );
    expect(
      migrateLegacyCachePath('/var/mobile/moe-cover/cover_1.jpg'),
      '/var/mobile/kesong-cover/cover_1.jpg',
    );
    expect(
      migrateLegacyCachePath('/data/user/0/app/files/kesong-audio/a.mp3'),
      '/data/user/0/app/files/kesong-audio/a.mp3',
    );
    final entry = CacheEntry.fromJson(<String, dynamic>{
      'id': 'kugou:1',
      'track': _track('1').toJson(),
      'file': '/tmp/moe-audio/kugou_1.mp3',
      'size': 10,
      'addedAt': 1,
      'atime': 2,
      'coverPath': '/tmp/moe-cover/kugou_1.jpg',
      'via': 'kugou',
    });
    expect(entry!.file, '/tmp/kesong-audio/kugou_1.mp3');
    expect(entry.coverPath, '/tmp/kesong-cover/kugou_1.jpg');
  });

  group('播放器下载与导出准备', () {
    test('批量下载/批量导出等未传上下文的入口仍按全局音质', () async {
      final h = _PlayerCacheHarness();
      await h.boot();
      final settings = h.container.read(appSettingsProvider.notifier);
      settings.setQualityPreference(AudioQualityPreference.high);
      settings.setSearchAuditionQuality(AudioQualityPreference.lossless);
      final before = KesongLog.instance.memoryCount;
      await h.controller.downloadTrackOffline(kTrackA);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await h.controller.prepareExportEntry(kTrackB);
      final resolves = KesongLog.instance.entries
          .skip(before)
          .where((entry) => entry.event == 'resolve.start')
          .toList();
      expect(resolves, hasLength(2));
      expect(
        resolves.map((entry) => entry.fields['preference']),
        everyElement('high'),
      );
    });

    test('下载已有自动缓存：直接转为已下载保留，不重复取流', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      final track = kTrackA;
      native.putFile(track.id, 1000 * 1000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          track.id: _entry(track, size: 1000 * 1000).toJson(),
        }),
      );
      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (t) async {
            resolves++;
            return const PlayUrl(url: 'https://example.test/should-not.mp3');
          };
        },
      );
      await h.boot();
      await h.controller.downloadTrackOffline(track);

      expect(resolves, 0);
      expect(h.cache.entries[track.id]?.downloaded, isTrue);
      expect(h.native.cacheCalls, isEmpty);
      expect(h.native.clearKeepCalls, isEmpty);
    });

    test('导出准备：已有达标缓存直接复用并转为已下载，不重新取流', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 3000 * 1000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            size: 3000 * 1000,
            bitrate: 999000,
            kbps: 900,
          ).toJson(),
        }),
      );
      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            return const PlayUrl(url: 'https://example.test/should-not.flac');
          };
        },
      );
      await h.boot();
      final prepared = await h.controller.prepareExportEntry(
        kTrackA,
        preference: AudioQualityPreference.lossless,
      );

      expect(resolves, 0);
      expect(prepared.note, isNull);
      expect(prepared.entry.downloaded, isTrue);
      expect(prepared.entry.bitrate, 999000);
      expect(h.cache.downloadedCount, 1);
    });

    test('导出准备：低档缓存按所选音质在线升级，升级后转为已下载', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative()..onSize = ((url, key) => 3000 * 1000);
      native.putFile(kTrackA.id, 1000 * 1000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            size: 1000 * 1000,
            bitrate: 128000,
            kbps: 128,
          ).toJson(),
        }),
      );
      var resolves = 0;
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async {
            resolves++;
            return const PlayUrl(
              url: 'https://example.test/lossless-a.flac',
              format: 'flac',
              bitrate: 999000,
            );
          };
        },
      );
      await h.boot();
      final prepared = await h.controller.prepareExportEntry(
        kTrackA,
        preference: AudioQualityPreference.lossless,
      );

      expect(resolves, 1);
      expect(prepared.note, isNull);
      expect(prepared.entry.downloaded, isTrue);
      expect(prepared.entry.bitrate, 999000);
      expect(prepared.entry.size, 3000 * 1000);
      expect(h.cache.entries[kTrackA.id]!.downloaded, isTrue);
    });

    test('导出准备：音源没有所选音质时降级并返回说明', () async {
      final native = FakeCacheNative()..onSize = ((url, key) => 1000 * 1000);
      final h = _PlayerCacheHarness(
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async => const PlayUrl(
            url: 'https://example.test/std.mp3',
            format: 'mp3',
            bitrate: 128000,
          );
        },
      );
      await h.boot();
      final prepared = await h.controller.prepareExportEntry(
        kTrackA,
        preference: AudioQualityPreference.lossless,
      );

      expect(prepared.entry.downloaded, isTrue);
      expect(prepared.entry.bitrate, 128000);
      expect(prepared.note, '音源没有无损音质，已按标准导出');
      expect(h.cache.entries[kTrackA.id]!.downloaded, isTrue);
      expect(h.cache.downloadedCount, 1);
    });

    test('导出准备：在线失败时回退已有低档缓存并转为已下载', () async {
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(kTrackA.id, 1000 * 1000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          kTrackA.id: _entry(
            kTrackA,
            size: 1000 * 1000,
            bitrate: 128000,
            kbps: 128,
          ).toJson(),
        }),
      );
      final h = _PlayerCacheHarness(
        store: store,
        native: native,
        configure: (kugou) {
          kugou.onResolve = (track) async =>
              throw const SourceException('网络开小差了');
        },
      );
      await h.boot();
      final prepared = await h.controller.prepareExportEntry(
        kTrackA,
        preference: AudioQualityPreference.lossless,
      );

      expect(prepared.entry.downloaded, isTrue);
      expect(prepared.entry.size, 1000 * 1000);
      expect(prepared.note, contains('在线获取失败'));
      expect(prepared.note, contains('标准'));
      expect(h.cache.entries[kTrackA.id]!.downloaded, isTrue);
      expect(h.cache.progress, isEmpty);
    });

    test('导出准备：没有缓存且在线失败时抛出，不写入条目', () async {
      final h = _PlayerCacheHarness(
        configure: (kugou) {
          kugou.onResolve = (track) async =>
              throw const SourceException('网络开小差了');
        },
      );
      await h.boot();
      await expectLater(
        h.controller.prepareExportEntry(
          kTrackA,
          preference: AudioQualityPreference.lossless,
        ),
        throwsA(isA<SourceException>()),
      );
      expect(h.cache.entries, isEmpty);
      expect(h.cache.downloadedCount, 0);
    });
  });

  test('缓存失败记录具体原因并支持原参数一键重试成功', () async {
    final beforeLogs = KesongLog.instance.memoryCount;
    final h = _CacheHarness();
    await h.boot();
    final track = _track('FAIL_RETRY', title: '失败重试');
    const playUrl = PlayUrl(
      url: 'https://cdn.test/retry.mp3?sign=secret',
      format: 'mp3',
      bitrate: 128000,
    );
    h.native.onFail = (url, key) => url.contains('/retry.mp3');
    await expectLater(
      h.controller.cachePlaybackResult(track: track, url: playUrl, via: track),
      throwsA(isA<CacheNativeException>()),
    );
    expect(h.state.progress[track.id]?.isError, isTrue);
    expect(h.state.progress[track.id]?.message, contains('模拟下载失败'));
    expect(h.controller.canRetryFailed(track.id), isTrue);
    final failedLog = KesongLog.instance.entries
        .skip(beforeLogs)
        .where((entry) => entry.event == 'cache.failed')
        .single;
    expect(failedLog.category, 'cache');
    expect(failedLog.fields['host'], 'cdn.test');
    expect(failedLog.fields['reason'], contains('模拟下载失败'));
    expect('${failedLog.fields['reason']}'.contains('sign=secret'), isFalse);

    h.native.onFail = null;
    await h.controller.retryFailed(track.id);
    await _waitFor(() => h.state.entries[track.id] != null, reason: '重试后应写入缓存');
    expect(h.state.progress[track.id], isNull);
    expect(h.controller.canRetryFailed(track.id), isFalse);
    expect(
      h.native.cacheCalls
          .where((call) => call.startsWith('${track.id}|'))
          .length,
      2,
    );
  });
}

class _DelayedResolver implements CommunityResolver {
  _DelayedResolver({
    required this.name,
    required this.delay,
    required this.url,
  });

  @override
  final String name;
  @override
  String get id => name;
  @override
  Set<MusicSource> get supports => <MusicSource>{MusicSource.kugou};

  final Duration delay;
  final PlayUrl url;

  @override
  Future<PlayUrl> resolve(Track track) async {
    await Future<void>.delayed(delay);
    return url;
  }
}
