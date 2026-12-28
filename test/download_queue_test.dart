import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/data/cache_native.dart';
import 'package:kesong/features/library/download_queue_controller.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/library/models/download_queue_models.dart';
import 'package:kesong/features/player/data/source_registry.dart';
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
}) {
  return Track(
    id: 'kugou:$ref',
    source: MusicSource.kugou,
    title: title,
    artist: artist,
    ref: ref,
    duration: seconds,
  );
}

String _safeName(String key) => key.replaceAll(RegExp(r'[:/\\?%*|"<>]'), '_');

CacheEntry _entry(
  Track track, {
  int size = 1024 * 1000,
  int atime = 100,
  String viaSource = 'kugou',
  int? bitrate,
  int? kbps,
  bool downloaded = false,
}) {
  return CacheEntry(
    id: track.id,
    track: track,
    file: '/fake/audio/${_safeName(track.id)}.m4a',
    size: size,
    addedAt: atime,
    atime: atime,
    viaSource: viaSource,
    viaRef: track.ref,
    duration: track.duration,
    bitrate: bitrate,
    kbps: kbps,
    resolveRev: kCacheResolveRev,
    downloaded: downloaded,
  );
}

Future<void> _waitFor(bool Function() condition, {String? reason}) async {
  for (var i = 0; i < 600; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail(reason ?? '等待条件超时');
}

class _QueueHarness {
  _QueueHarness({MemoryKeyValueStore? store, FakeCacheNative? native})
    : store = store ?? MemoryKeyValueStore(),
      native = native ?? FakeCacheNative(),
      engine = FakePlayerEngine(),
      kugou = FakeKugouClient() {
    clock = PlaybackClock(nowMicros: () => now);
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        cacheNativeProvider.overrideWithValue(this.native),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(buildTestCatalog(kugou: kugou)),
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

  CacheController get cacheController =>
      container.read(cacheControllerProvider.notifier);
  CacheState get cache => container.read(cacheControllerProvider);
  DownloadQueueController get queue =>
      container.read(downloadQueueProvider.notifier);
  DownloadQueueState get queueState => container.read(downloadQueueProvider);
  AppSettings get settings => container.read(appSettingsProvider);

  Future<void> boot() async {
    container.read(playerControllerProvider);
    container.read(libraryControllerProvider);
    await container.read(libraryControllerProvider.notifier).ensureReady();
    await container.read(cacheControllerProvider.notifier).ensureReady();
    await queue.ensureReady();
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }

  Future<void> seedCache(List<CacheEntry> entries) async {
    await store.setString(
      kCacheIndexKey,
      jsonEncode(<String, Object?>{for (final e in entries) e.id: e.toJson()}),
    );
    for (final entry in entries) {
      native.putFile(entry.id, entry.size);
    }
  }

  Future<void> seedQueue({
    required bool paused,
    required List<DownloadJob> jobs,
  }) async {
    await store.setString(
      kDownloadQueueKey,
      jsonEncode(<String, Object?>{
        'version': 1,
        'paused': paused,
        'jobs': <Object?>[for (final job in jobs) job.toJson()],
      }),
    );
  }
}

DownloadJob _job(
  Track track, {
  DownloadJobStatus status = DownloadJobStatus.queued,
  AudioQualityPreference preference = AudioQualityPreference.high,
  String? error,
}) {
  return DownloadJob(
    track: track,
    preference: preference,
    status: status,
    addedAt: 1,
    error: error,
  );
}

void main() {
  group('批量离线下载队列', () {
    test('整单按顺序逐首下载：跳过已下载、去重、完成后清空队列并落盘', () async {
      final a = _track('A', title: '稻香');
      final b = _track('B', title: '晴天');
      final c = _track('C', title: '夜曲');
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(c.id, 1024 * 1000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          c.id: _entry(c, downloaded: true).toJson(),
        }),
      );
      final h = _QueueHarness(store: store, native: native);
      await h.boot();

      final result = await h.queue.enqueueTracks(<Track>[
        a,
        b,
        c,
        a,
      ], preference: AudioQualityPreference.high);
      expect(result.added, 2);
      expect(result.skippedDownloaded, 1);
      expect(result.skippedQueued, 0);

      await _waitFor(
        () =>
            h.queueState.jobs.isEmpty &&
            h.cache.entries[a.id]?.downloaded == true &&
            h.cache.entries[b.id]?.downloaded == true,
        reason: '队列没有在限时内下载完',
      );
      final audioKeys = native.cacheCalls
          .map((call) => call.split('|').first)
          .toList();
      expect(audioKeys, <String>[a.id, b.id]);
      expect(native.maxConcurrent, 1);
      expect(h.cache.entries[a.id]!.bitrate, 320000);
      expect(h.cache.entries[a.id]!.downloaded, isTrue);
      expect(h.cache.entries[c.id]!.downloaded, isTrue);
      expect(
        native.cacheCalls.any((call) => call.startsWith('${c.id}|')),
        isFalse,
      );
      for (var i = 0; i < 100; i++) {
        final raw = await store.getString(kDownloadQueueKey);
        if (raw != null && (jsonDecode(raw)['jobs'] as List).isEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final saved = jsonDecode((await store.getString(kDownloadQueueKey))!);
      expect(saved['paused'], isFalse);
      expect((saved['jobs'] as List), isEmpty);

      final again = await h.queue.enqueueTracks(<Track>[
        a,
        b,
      ], preference: AudioQualityPreference.high);
      expect(again.added, 0);
      expect(again.skippedDownloaded, 2);
    });

    test('暂停会中断正在下载的任务且不记为失败；继续后重新按顺序下完', () async {
      final a = _track('A');
      final b = _track('B');
      final h = _QueueHarness();
      await h.boot();
      final gate = Completer<void>();
      h.native.gate = gate;

      await h.queue.enqueueTracks(<Track>[
        a,
        b,
      ], preference: AudioQualityPreference.high);
      await _waitFor(
        () =>
            h.queueState.activeJob?.id == a.id &&
            h.cache.progress[a.id]?.state == 'downloading' &&
            h.native.cacheCalls.isNotEmpty,
        reason: '第一首没有进入下载中',
      );
      expect(h.native.cacheCalls.single.split('|').first, a.id);

      await h.queue.pauseQueue();
      await _waitFor(
        () => h.cache.progress[a.id] == null && h.native.activeDownloads == 0,
        reason: '暂停后当前下载没有停止',
      );
      expect(h.queueState.paused, isTrue);
      expect(h.queueState.jobs.map((job) => job.status), <DownloadJobStatus>[
        DownloadJobStatus.paused,
        DownloadJobStatus.paused,
      ]);
      expect(h.queueState.failedCount, 0);
      expect(h.native.cancelCalls, contains(a.id));
      expect(h.cache.progress[a.id], isNull);
      expect(h.cache.entries[a.id], isNull);
      final pausedSaved = jsonDecode(
        (await h.store.getString(kDownloadQueueKey))!,
      );
      expect(pausedSaved['paused'], isTrue);

      // 暂停期间点继续前，保持原任务不自动重新开始。
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(h.cache.progress[a.id], isNull);

      h.native.gate = null;
      await h.queue.resumeQueue();
      await _waitFor(
        () =>
            h.queueState.jobs.isEmpty &&
            !h.queueState.paused &&
            h.cache.entries[a.id]?.downloaded == true &&
            h.cache.entries[b.id]?.downloaded == true,
        reason: '继续后队列没有完成',
      );
      expect(h.native.maxConcurrent, 1);
    });

    test('取消当前下载后自动接着下下一首，被取消的歌不标记失败', () async {
      final a = _track('A');
      final b = _track('B');
      final h = _QueueHarness();
      await h.boot();
      h.native.gate = Completer<void>();
      await h.queue.enqueueTracks(<Track>[
        a,
        b,
      ], preference: AudioQualityPreference.high);
      await _waitFor(
        () =>
            h.native.cacheCalls.length == 1 &&
            h.queueState.activeJob?.id == a.id,
        reason: '第一首没有开始',
      );
      h.native.gate = null;
      await h.queue.cancelJob(a.id);
      await _waitFor(
        () =>
            h.queueState.jobs.isEmpty &&
            h.cache.entries[b.id]?.downloaded == true &&
            h.cache.progress[a.id] == null,
        reason: '取消后没有继续完成下一首',
      );
      expect(h.queueState.failedCount, 0);
      expect(h.native.cancelCalls, contains(a.id));
      expect(h.cache.entries[a.id], isNull);
    });

    test('失败任务保留错误原因并可从队列重试；清空失败后进度提示也一起消失', () async {
      final a = _track('A');
      final b = _track('B');
      final c = _track('C');
      final h = _QueueHarness();
      await h.boot();
      var failA = true;
      var failC = true;
      h.native.onFail = (url, key) {
        if (key == a.id) return failA;
        if (key == c.id) return failC;
        return false;
      };
      await h.queue.enqueueTracks(<Track>[
        a,
        b,
      ], preference: AudioQualityPreference.high);
      await _waitFor(
        () =>
            h.cache.entries[b.id]?.downloaded == true &&
            h.queueState.failedCount == 1,
        reason: '一首失败后队列没有继续下一首',
      );
      final failedJob = h.queueState.jobs.single;
      expect(failedJob.id, a.id);
      expect(failedJob.status, DownloadJobStatus.failed);
      expect(failedJob.error, '模拟下载失败');
      expect(h.cache.progress[a.id]?.state, 'error');
      expect(h.cache.progress[a.id]?.message, '模拟下载失败');

      failA = false;
      await h.queue.retryJob(a.id);
      await _waitFor(
        () =>
            h.queueState.jobs.isEmpty &&
            h.cache.entries[a.id]?.downloaded == true &&
            h.cache.progress[a.id] == null,
        reason: '重试失败任务后没有下载成功',
      );

      await h.queue.enqueueTracks(<Track>[
        c,
      ], preference: AudioQualityPreference.high);
      await _waitFor(
        () => h.queueState.failedCount == 1,
        reason: '第三首没有进入失败状态',
      );
      expect(h.cache.progress[c.id]?.state, 'error');
      await h.queue.clearFailed();
      expect(h.queueState.jobs, isEmpty);
      expect(h.queueState.failedCount, 0);
      expect(h.cache.progress[c.id], isNull);
      expect(h.cache.entries[c.id], isNull);
    });

    test('仅 Wi-Fi 下载：移动网络下进入等待，关闭仅 Wi-Fi 后自动继续', () async {
      final a = _track('A');
      final h = _QueueHarness();
      await h.boot();
      h.container.read(appSettingsProvider.notifier).setDownloadWifiOnly(true);
      h.native.networkTypeValue = DownloadNetworkType.mobile;
      await h.queue.enqueueTracks(<Track>[
        a,
      ], preference: AudioQualityPreference.high);
      await _waitFor(
        () => h.queueState.waitingWifi && h.queueState.jobs.length == 1,
        reason: '移动网络下没有进入等待 Wi-Fi',
      );
      expect(h.queueState.jobs.single.status, DownloadJobStatus.waitingWifi);
      expect(h.native.cacheCalls, isEmpty);
      expect(h.cache.progress[a.id], isNull);
      final saved = jsonDecode((await h.store.getString(kDownloadQueueKey))!);
      expect(saved['paused'], isFalse);
      expect((saved['jobs'] as List).single['status'], 'waitingWifi');

      // 等待时再点继续仍不能绕过仅 Wi-Fi 限制。
      await h.queue.resumeQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.queueState.jobs.single.status, DownloadJobStatus.waitingWifi);
      expect(h.native.cacheCalls, isEmpty);

      // 网络切回 Wi-Fi 后重新检查：模拟用户点「继续/重新检查」。
      h.native.networkTypeValue = DownloadNetworkType.wifi;
      await h.queue.resumeQueue();
      await _waitFor(
        () =>
            h.queueState.jobs.isEmpty &&
            h.cache.entries[a.id]?.downloaded == true,
        reason: '切回 Wi-Fi 后没有继续下载',
      );

      // 第二个任务：等待 Wi-Fi 期间直接关闭仅 Wi-Fi，应自动开始。
      final b = _track('B');
      h.native.networkTypeValue = DownloadNetworkType.mobile;
      h.container.read(appSettingsProvider.notifier).setDownloadWifiOnly(true);
      await h.queue.enqueueTracks(<Track>[
        b,
      ], preference: AudioQualityPreference.standard);
      await _waitFor(() => h.queueState.waitingWifi, reason: '第二首没有等待 Wi-Fi');
      h.container.read(appSettingsProvider.notifier).setDownloadWifiOnly(false);
      await _waitFor(
        () =>
            h.queueState.jobs.isEmpty &&
            h.cache.entries[b.id]?.downloaded == true,
        reason: '关闭仅 Wi-Fi 后没有自动继续下载',
      );
      expect(h.cache.entries[b.id]!.qualityLabel, '标准');
    });

    test('网络类型查询异常时按非 Wi-Fi 处理，避免偷偷消耗流量', () async {
      final a = _track('A');
      final h = _QueueHarness();
      await h.boot();
      h.container.read(appSettingsProvider.notifier).setDownloadWifiOnly(true);
      h.native.networkTypeValue = DownloadNetworkType.unknown;
      await h.queue.enqueueTracks(<Track>[
        a,
      ], preference: AudioQualityPreference.high);
      await _waitFor(() => h.queueState.waitingWifi, reason: '未知网络未暂停下载');
      expect(h.native.cacheCalls, isEmpty);
    });

    test('重启恢复：已完成剔除、下载中与等待 Wi-Fi 回到排队、失败保留；暂停状态保持', () async {
      final a = _track('A');
      final b = _track('B');
      final c = _track('C');
      final d = _track('D');
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      native.putFile(c.id, 1024 * 1000);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{
          c.id: _entry(c, downloaded: true).toJson(),
        }),
      );
      await store.setString(
        kDownloadQueueKey,
        jsonEncode(<String, Object?>{
          'version': 1,
          'paused': false,
          'jobs': <Object?>[
            _job(a, status: DownloadJobStatus.downloading).toJson(),
            _job(
              b,
              status: DownloadJobStatus.waitingWifi,
              preference: AudioQualityPreference.standard,
            ).toJson(),
            _job(c, status: DownloadJobStatus.queued).toJson(),
            _job(d, status: DownloadJobStatus.failed, error: '之前失败了').toJson(),
          ],
        }),
      );
      final h = _QueueHarness(store: store, native: native);
      await h.boot();
      // 恢复后自动开始下排队中的任务（a 默认无线限制）。
      await _waitFor(
        () =>
            h.cache.entries[a.id]?.downloaded == true &&
            h.cache.entries[b.id]?.downloaded == true,
        reason: '恢复后未完成的任务没有自动继续',
      );
      await _waitFor(
        () => h.queueState.jobs.length == 1,
        reason: '失败任务不应被自动移除',
      );
      final remaining = h.queueState.jobs.single;
      expect(remaining.id, d.id);
      expect(remaining.status, DownloadJobStatus.failed);
      expect(remaining.error, '之前失败了');
      expect(h.cache.entries[c.id]?.downloaded, isTrue);
      expect(h.cache.entries[b.id]!.qualityLabel, '标准');
      expect(
        native.cacheCalls.any((call) => call.startsWith('${c.id}|')),
        isFalse,
      );
      expect(
        native.cacheCalls.any((call) => call.startsWith('${d.id}|')),
        isFalse,
      );
    });

    test('重启恢复：暂停的队列不会自动开下，继续后才开始', () async {
      final a = _track('A');
      final b = _track('B');
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      await store.setString(
        kDownloadQueueKey,
        jsonEncode(<String, Object?>{
          'version': 1,
          'paused': true,
          'jobs': <Object?>[
            _job(a, status: DownloadJobStatus.paused).toJson(),
            _job(b, status: DownloadJobStatus.failed, error: '失败保留').toJson(),
          ],
        }),
      );
      final h = _QueueHarness(store: store, native: native);
      await h.boot();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(h.queueState.paused, isTrue);
      expect(h.queueState.jobs.length, 2);
      expect(h.queueState.jobs.first.status, DownloadJobStatus.paused);
      expect(native.cacheCalls, isEmpty);

      await h.queue.resumeQueue();
      await _waitFor(
        () =>
            h.queueState.jobs.length == 1 &&
            h.cache.entries[a.id]?.downloaded == true,
        reason: '恢复暂停队列后没有下载',
      );
      expect(h.queueState.paused, isFalse);
      expect(h.queueState.jobs.single.id, b.id);
      expect(h.queueState.jobs.single.status, DownloadJobStatus.failed);
    });

    test('队列存档损坏时安全降级为空队列，不影响正常下载', () async {
      final a = _track('A');
      final store = MemoryKeyValueStore();
      await store.setString(kDownloadQueueKey, '{not json');
      final h = _QueueHarness(store: store);
      await h.boot();
      expect(h.queueState.loaded, isTrue);
      expect(h.queueState.jobs, isEmpty);
      expect(h.queueState.paused, isFalse);
      final result = await h.queue.enqueueTracks(<Track>[
        a,
      ], preference: AudioQualityPreference.high);
      expect(result.added, 1);
      await _waitFor(
        () => h.cache.entries[a.id]?.downloaded == true,
        reason: '存档损坏后无法正常下载',
      );
    });

    test('低档自动缓存按所选音质在线升级；升级失败回退旧缓存并转为已下载', () async {
      final a = _track('A', seconds: 100);
      final b = _track('B', seconds: 100);
      final store = MemoryKeyValueStore();
      final native = FakeCacheNative();
      final lowA = _entry(a, size: 1024 * 1024, bitrate: 128000, kbps: 128);
      final lowB = _entry(b, size: 1024 * 1024, bitrate: 128000, kbps: 128);
      native.putFile(a.id, lowA.size);
      native.putFile(b.id, lowB.size);
      await store.setString(
        kCacheIndexKey,
        jsonEncode(<String, Object?>{a.id: lowA.toJson(), b.id: lowB.toJson()}),
      );
      var failUpgradeB = true;
      final h = _QueueHarness(store: store, native: native);
      var resolves = 0;
      h.kugou.onResolve = (track) async {
        resolves++;
        return const PlayUrl(
          url: 'https://example.test/high.mp3',
          format: 'mp3',
          bitrate: 320000,
        );
      };
      native.onSize = (url, key) {
        if (key == '${a.id}#up') return 5 * 1024 * 1024;
        return 1024 * 1024;
      };
      native.onFail = (url, key) => key == '${b.id}#up' && failUpgradeB;
      await h.boot();

      await h.queue.enqueueTracks(<Track>[
        a,
      ], preference: AudioQualityPreference.high);
      await _waitFor(
        () =>
            h.queueState.jobs.isEmpty &&
            h.cache.entries[a.id]?.downloaded == true,
        reason: '低档缓存升级没有完成',
      );
      final upgraded = h.cache.entries[a.id]!;
      expect(upgraded.downloaded, isTrue);
      expect(upgraded.bitrate, 320000);
      expect(upgraded.qualityLabel, '高品');
      expect(upgraded.size, 5 * 1024 * 1024);
      expect(
        native.cacheCalls.any((call) => call.startsWith('${a.id}#up|')),
        isTrue,
      );
      expect(resolves, 1);
      expect(native.files.keys, contains(_safeName(a.id)));

      failUpgradeB = false;
      await h.queue.enqueueTracks(<Track>[
        b,
      ], preference: AudioQualityPreference.high);
      await _waitFor(
        () =>
            h.queueState.jobs.isEmpty &&
            h.cache.entries[b.id]?.downloaded == true &&
            h.cache.progress[b.id] == null,
        reason: '升级失败回退旧缓存没有完成',
      );
      final fallback = h.cache.entries[b.id]!;
      expect(fallback.downloaded, isTrue);
      expect(fallback.bitrate, 128000);
      expect(fallback.qualityLabel, '标准');
      expect(fallback.size, 1024 * 1024);
      expect(h.queueState.failedCount, 0);
      expect(h.cache.progress[b.id], isNull);
      // 升级失败后的临时文件要清掉，旧缓存文件保留。
      expect(native.files.keys, contains(_safeName(b.id)));
      expect(native.files.keys, isNot(contains(_safeName('${b.id}#up'))));
    });

    test('空间估算区分三档音质，缺时长按 210 秒兜底', () {
      final known = Track(
        id: 'kugou:x',
        source: MusicSource.kugou,
        title: 'x',
        artist: 'y',
        ref: 'x',
        duration: 200,
      );
      final unknown = Track(
        id: 'kugou:y',
        source: MusicSource.kugou,
        title: 'y',
        artist: 'y',
        ref: 'y',
      );
      final zero = Track(
        id: 'kugou:z',
        source: MusicSource.kugou,
        title: 'z',
        artist: 'y',
        ref: 'z',
        duration: 0,
      );
      expect(
        estimateDownloadBytes(<Track>[known], AudioQualityPreference.lossless),
        200 * 112500,
      );
      expect(
        estimateDownloadBytes(<Track>[known], AudioQualityPreference.high),
        200 * 40000,
      );
      expect(
        estimateDownloadBytes(<Track>[known], AudioQualityPreference.standard),
        200 * 16000,
      );
      expect(
        estimateDownloadBytes(<Track>[unknown], AudioQualityPreference.high),
        210 * 40000,
      );
      expect(
        estimateDownloadBytes(<Track>[zero], AudioQualityPreference.standard),
        210 * 16000,
      );
      expect(estimateDownloadBytes(<Track>[], AudioQualityPreference.high), 0);
    });
  });
}
