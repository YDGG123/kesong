import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/account/account_controller.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/data/account_http.dart';
import 'package:kesong/features/account/data/account_repository.dart';
import 'package:kesong/features/account/data/kugou_account_api.dart';
import 'package:kesong/features/account/data/secure_session_store.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/library/models/library_models.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';

import 'support/fakes.dart';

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
  bool legacy = false,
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
    lyricV: lrc == null ? null : 2,
    bitrate: bitrate,
    kbps: kbps,
    duration: track.duration,
    resolveRev: legacy ? null : kCacheResolveRev,
  );
}

Future<void> _waitFor(bool Function() condition, {String? reason}) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail(reason ?? '等待条件超时');
}

class _NeverHttp extends AccountHttp {
  @override
  Future<AccountHttpResponse> send(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    List<int>? body,
    Duration timeout = const Duration(seconds: 10),
  }) {
    throw UnimplementedError('测试里不应该发真实网络请求：$url');
  }
}

class _OfflineRepo extends AccountRepository {
  _OfflineRepo()
    : super(
        api: KugouAccountApi(http: _NeverHttp(), store: MemoryKeyValueStore()),
        sessionStore: MemorySecureSessionStore(),
        store: MemoryKeyValueStore(),
      );

  @override
  Future<T> withAuth<T>(
    Future<T> Function(String token, String userid) run,
  ) async {
    throw const AccountHttpException('测试离线');
  }
}

class _LoggedAccount extends AccountController {
  @override
  AccountState build() {
    return const AccountState(
      session: AccountSession(token: 'tok', userid: 'u1'),
      ready: true,
    );
  }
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
  }) : store = store ?? MemoryKeyValueStore(),
       native = native ?? FakeCacheNative() {
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        cacheNativeProvider.overrideWithValue(this.native),
        if (realCloud) ...[
          accountControllerProvider.overrideWith(_LoggedAccount.new),
          accountRepositoryProvider.overrideWithValue(_OfflineRepo()),
        ] else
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
        playerEngineProvider.overrideWithValue(engine),
        kugouClientProvider.overrideWithValue(kugou),
        musicCatalogProvider.overrideWithValue(buildTestCatalog(kugou: kugou)),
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

    test('无损优先遇到标准缓存：先在线升级，成功后播放无损流并替换缓存', () async {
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
              url: 'https://example.test/lossless-a.flac',
              format: 'flac',
              bitrate: 999000,
            );
          };
        },
      );
      await h.boot();
      await h.controller.playTrack(kTrackA);

      expect(resolves, 1);
      expect(h.engine.loads.single.url, 'https://example.test/lossless-a.flac');
      expect(h.state.status, PlaybackStatus.playing);
      expect(h.state.playbackBitrate, 999000);
      await _waitFor(
        () => h.cache.entries[kTrackA.id]?.bitrate == 999000,
        reason: '播放无损流后应在后台把标准缓存替换成无损',
      );
      expect(h.cache.entries[kTrackA.id]?.bitrate, 999000);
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
      await h.controller.playTrack(kTrackA);

      expect(resolves, 0);
      expect(h.engine.loads.single.url, 'file:///fake/audio/kugou_hashA.m4a');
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
}
