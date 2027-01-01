import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state/app_settings.dart';
import '../../core/diagnostics/kesong_log.dart';
import '../account/active_account.dart';
import '../account/cloud_library_controller.dart';
import '../player/data/prefs.dart';
import '../player/models/lyric.dart';
import '../player/models/quality_preference.dart';
import '../player/models/track.dart';
import 'data/cache_native.dart';
import 'models/cache_models.dart';

const String kCacheIndexKey = 'kesong.cache.v1';

/// 当前取流规则版本，写进缓存条目；旧版本（没有 rv 或 rv 更小）的酷狗高品/无损
const int kCacheResolveRev = 2;
const int kCacheMaxConcurrent = 2;

final cacheNativeProvider = Provider<CacheNative>((ref) {
  final native = KesongCacheNative();
  ref.onDispose(native.dispose);
  return native;
});

/// 缓存上限由设置持久化（默认 2GB），测试可以覆盖成小值来验证淘汰。
final cacheLimitBytesProvider = Provider<int>((ref) {
  return ref.watch(
    appSettingsProvider.select((settings) => settings.cacheLimitBytes),
  );
});

final cacheControllerProvider = NotifierProvider<CacheController, CacheState>(
  CacheController.new,
);

class _CacheRetryRequest {
  const _CacheRetryRequest({
    required this.track,
    required this.url,
    required this.via,
    required this.resolverName,
    required this.preference,
    required this.downloaded,
  });

  final Track track;
  final PlayUrl url;
  final Track via;
  final String? resolverName;
  final AudioQualityPreference? preference;
  final bool downloaded;
}

class CacheController extends Notifier<CacheState> {
  late CacheNative _native;
  late KeyValueStore _store;
  late int _limitBytes;
  Future<void>? _indexFuture;
  StreamSubscription<Map<String, dynamic>>? _events;
  final Map<String, ({String raw, String? format})> _pendingLyrics =
      <String, ({String raw, String? format})>{};
  final Map<String, _CacheRetryRequest> _retryRequests =
      <String, _CacheRetryRequest>{};

  int _inFlight = 0;
  int _clearEpoch = 0;
  final List<Completer<void>> _waiting = <Completer<void>>[];

  @override
  CacheState build() {
    _native = ref.read(cacheNativeProvider);
    _store = ref.read(keyValueStoreProvider);
    _limitBytes = ref.read(cacheLimitBytesProvider);
    ref.listen<int>(cacheLimitBytesProvider, (_, next) {
      if (next == _limitBytes) return;
      _limitBytes = next;
      unawaited(_pruneAfterLimitChange());
    });
    ref.onDispose(() {
      _events?.cancel();
    });
    _indexFuture = _loadIndex();
    unawaited(_reconcileAfterIndex());
    return const CacheState();
  }

  /// 播放前只等本地索引读完；原生对账在后台进行，不阻塞起播。
  Future<void> ensureReady() => _indexFuture ?? Future<void>.value();

  Future<void> _loadIndex() async {
    var entries = <String, CacheEntry>{};
    try {
      final raw = await _store.getString(kCacheIndexKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final item in decoded.values) {
            final entry = CacheEntry.fromJson(item);
            if (entry != null) entries[entry.id] = entry;
          }
        }
      }
    } catch (_) {
      // 索引损坏当空库，不阻断启动；下面原生对账会把残留文件清掉。
      entries = <String, CacheEntry>{};
    }
    // 旧版本把搜索接口的 Audioid（Scid）误当 album_audio_id，酷狗高品/无损缓存
    // 里可能存着别的歌的音频；这些旧条目一次性作废，文件在下面的对账里清掉。
    entries.removeWhere(_staleResolveEntry);
    if (!ref.mounted) return;
    state = state.copyWith(
      entries: Map<String, CacheEntry>.unmodifiable(entries),
    );
  }

  static bool _staleResolveEntry(String _, CacheEntry entry) {
    final rev = entry.resolveRev;
    if (rev != null && rev >= kCacheResolveRev) return false;
    if (entry.viaSource != 'kugou') return false;
    return (entry.kbps ?? 0) >= 192 || (entry.bitrate ?? 0) >= 192000;
  }

  Future<void> _reconcileAfterIndex() async {
    await _indexFuture;
    if (!ref.mounted) return;
    var entries = state.entries;
    try {
      final stat = await _native.stat();
      if (!ref.mounted) return;
      final files = await _native.list();
      if (!ref.mounted) return;
      final byName = <String, CacheFileInfo>{
        for (final file in files) file.name: file,
      };
      final used = <String>{};
      final reconciled = <String, CacheEntry>{};
      for (final entry in entries.values) {
        final name = _safeName(entry.id);
        final hit = byName[name];
        if (hit == null || hit.size <= 0) continue;
        used.add(name);
        reconciled[entry.id] = entry.copyWith(file: hit.path, size: hit.size);
      }
      // 没人认领的残留文件（崩溃、换 key、下到一半）直接清掉。
      for (final file in files) {
        if (used.contains(file.name)) continue;
        try {
          await _native.deleteKey(file.name);
        } catch (_) {}
      }
      entries = reconciled;
      if (!ref.mounted) return;
      state = state.copyWith(
        entries: Map<String, CacheEntry>.unmodifiable(entries),
        available: true,
        coverDir: stat.coverDir,
        ready: true,
        error: null,
      );
      await _save();
      await prune();
      unawaited(_backfillCovers());
      _events = _native.events.listen(
        _onEvent,
        onError: (_) {},
        cancelOnError: false,
      );
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        ready: true,
        available: false,
        error: error is CacheNativeException ? error.message : '缓存内核初始化失败',
      );
    }
  }

  void _onEvent(Map<String, dynamic> event) {
    final rawKey = event['key'] as String? ?? '';
    final kind = event['state'] as String? ?? '';
    if (rawKey.isEmpty || kind != 'progress' || !ref.mounted) return;
    // 换源重缓存用 `id#up` 临时 key，进度仍记在原曲目 id 下。
    final key = rawKey.endsWith('#up')
        ? rawKey.substring(0, rawKey.length - 3)
        : rawKey;
    if (!state.progress.containsKey(key) && state.entries[key] == null) return;
    final next = Map<String, CacheProgress>.of(state.progress);
    next[key] = CacheProgress(
      state: 'downloading',
      received: (event['received'] as num?)?.toInt() ?? 0,
      total: (event['total'] as num?)?.toInt() ?? 0,
    );
    state = state.copyWith(
      progress: Map<String, CacheProgress>.unmodifiable(next),
    );
  }

  CacheEntry? entryFor(String id) => state.entries[id];
  String? coverPathFor(String id) => state.entries[id]?.coverPath;

  Future<void> cachePlayback({
    required Track track,
    required PlayUrl url,
    required Track via,
    String? resolverName,
    AudioQualityPreference? preference,
  }) async {
    try {
      await cachePlaybackResult(
        track: track,
        url: url,
        via: via,
        resolverName: resolverName,
        preference: preference,
      );
    } catch (_) {
      // 播放链路不向上抛错：失败已记在 progress 里，由缓存页提示。
    }
  }

  /// 缓存一次播放/下载并返回缓存条目。失败会写入进度错误并抛出，
  Future<CacheEntry> cachePlaybackResult({
    required Track track,
    required PlayUrl url,
    required Track via,
    String? resolverName,
    AudioQualityPreference? preference,
    bool downloaded = false,
    bool Function()? isCancelled,
  }) async {
    await ensureReady();
    if (isCancelled?.call() == true) throw const CacheDownloadCanceled();
    if (!ref.mounted || !state.available) {
      throw const CacheNativeException('当前系统暂未接入离线缓存内核');
    }
    final rawUrl = url.url.trim();
    if (!rawUrl.startsWith('http')) {
      throw const CacheNativeException('没有可缓存的音频地址');
    }
    final existing = state.entries[track.id];
    if (existing != null &&
        existing.file.isNotEmpty &&
        existing.size > 0 &&
        existing.viaSource == via.source.id &&
        existing.viaResolver == resolverName &&
        (existing.bitrate ?? 0) >= (url.bitrate ?? 0)) {
      var next = existing;
      // 在线拿回来的还是同档（或更低）：这轮升级等于没有改善，写入 TTL 标记，
      // 避免每次冷启动都为了同一档音质反复在线取流。
      if (preference != null &&
          preference != AudioQualityPreference.standard &&
          existing.qualityRank < preference.expectedRank &&
          !existing.isUpgradeSkippedRecently(preference)) {
        next = next.copyWith(
          upgradeSkippedFor: preference.name,
          upgradeSkippedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
      }
      if (downloaded && !next.downloaded) {
        next = next.copyWith(downloaded: true);
      }
      if (!identical(next, existing)) return _saveEntry(next);
      return existing;
    }
    final active = state.progress[track.id];
    if (active != null && active.isActive) {
      throw const CacheNativeException('这首歌正在缓存，请稍后再试');
    }
    final epoch = _clearEpoch;
    state = state.copyWith(
      progress: Map<String, CacheProgress>.unmodifiable(<String, CacheProgress>{
        ...state.progress,
        track.id: const CacheProgress(state: 'queued'),
      }),
    );
    await _acquire();
    var tempKey = track.id;
    try {
      if (isCancelled?.call() == true) throw const CacheDownloadCanceled();
      if (!ref.mounted) throw const CacheNativeException('缓存已取消');
      state = state.copyWith(
        progress: Map<String, CacheProgress>.unmodifiable(
          <String, CacheProgress>{
            ...state.progress,
            track.id: const CacheProgress(state: 'downloading'),
          },
        ),
      );
      if (existing != null) {
        tempKey = '${track.id}#up';
        try {
          await _native.deleteKey(tempKey);
        } catch (_) {}
      }
      final result = await _native.cacheAudio(
        url: rawUrl,
        key: tempKey,
        ext: _extOf(rawUrl, url.format),
        headers: url.headers,
      );
      if (isCancelled?.call() == true) throw const CacheDownloadCanceled();
      if (result.size <= 0) {
        throw const CacheNativeException('下载到的文件是空的');
      }
      if (existing != null && result.size <= existing.size * 1.03) {
        // 新版本没明显更好：不把好文件替成差的；记下这次尝试及时间，
        // 在有效期内避免反复取流，过期后自动允许重试（防止风控抖动把低档缓存永久锁死）。
        try {
          await _native.deleteKey(tempKey);
        } catch (_) {}
        if (!ref.mounted) throw const CacheNativeException('缓存已取消');
        final current = state.entries[track.id];
        if (current?.id == existing.id) {
          final entry = current!.copyWith(
            upgradeSkippedFor: preference?.name,
            upgradeSkippedAtMs: DateTime.now().millisecondsSinceEpoch,
            downloaded: downloaded || current.downloaded,
          );
          final nextEntries = Map<String, CacheEntry>.of(state.entries)
            ..[track.id] = entry;
          final nextProgress = Map<String, CacheProgress>.of(state.progress)
            ..remove(track.id);
          state = state.copyWith(
            entries: Map<String, CacheEntry>.unmodifiable(nextEntries),
            progress: Map<String, CacheProgress>.unmodifiable(nextProgress),
          );
          await _save();
          return entry;
        }
        _clearProgress(track.id);
        throw const CacheNativeException('缓存条目已变化，请重试');
      }
      if (isCancelled?.call() == true) throw const CacheDownloadCanceled();
      var file = result.path;
      var size = result.size;
      if (existing != null) {
        final promoted = await _native.promote(from: tempKey, to: track.id);
        if (promoted.isEmpty) {
          throw const CacheNativeException('缓存文件转正失败');
        }
        file = promoted;
        size = result.size;
      }
      if (isCancelled?.call() == true) throw const CacheDownloadCanceled();
      if (!ref.mounted) throw const CacheNativeException('缓存已取消');
      if (!downloaded && _clearEpoch != epoch) {
        // 自动缓存期间用户清了自动缓存：别把刚清掉的条目又写回来。
        try {
          await _native.deleteKey(track.id);
        } catch (_) {}
        throw const CacheNativeException('缓存已清理');
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final duration = track.duration ?? existing?.duration ?? 0;
      final kbps = duration > 1
          ? (size * 8 / duration / 1000).round()
          : existing?.kbps;
      final pending = _pendingLyrics.remove(track.id);
      final entry = CacheEntry(
        id: track.id,
        track: track,
        file: file,
        size: size,
        addedAt: existing?.addedAt ?? now,
        atime: now,
        viaSource: via.source.id,
        viaRef: via.ref,
        viaResolver: resolverName,
        coverPath: existing?.coverPath,
        kbps: kbps,
        duration: duration > 0 ? duration : null,
        lrc: existing?.lrc ?? pending?.raw,
        lyricFormat: existing?.lrc != null
            ? existing?.lyricFormat
            : pending?.format,
        lyricV: existing?.lyricV ?? (pending != null ? 2 : null),
        bitrate: url.bitrate,
        resolveRev: kCacheResolveRev,
        upgradeSkippedFor: existing?.upgradeSkippedFor,
        upgradeSkippedAtMs: existing?.upgradeSkippedAtMs,
        downloaded: downloaded || (existing?.downloaded ?? false),
      );
      final nextEntries = Map<String, CacheEntry>.of(state.entries)
        ..[track.id] = entry;
      final nextProgress = Map<String, CacheProgress>.of(state.progress)
        ..remove(track.id);
      state = state.copyWith(
        entries: Map<String, CacheEntry>.unmodifiable(nextEntries),
        progress: Map<String, CacheProgress>.unmodifiable(nextProgress),
      );
      _retryRequests.remove(track.id);
      await _save();
      await prune();
      unawaited(_downloadCover(track.id, track.cover));
      return entry;
    } catch (error) {
      final canceled =
          error is CacheDownloadCanceled ||
          (error is CacheNativeException && error.isCanceled);
      if (canceled) {
        if (ref.mounted) _clearProgress(track.id);
        try {
          await _native.deleteKey(tempKey);
        } catch (_) {}
        throw const CacheDownloadCanceled();
      }
      final reason =
          error is CacheNativeException && error.message.trim().isNotEmpty
          ? error.message
          : '缓存失败：$error';
      if (ref.mounted) {
        _retryRequests[track.id] = _CacheRetryRequest(
          track: track,
          url: url,
          via: via,
          resolverName: resolverName,
          preference: preference,
          downloaded: downloaded,
        );
        final next = Map<String, CacheProgress>.of(state.progress);
        next[track.id] = CacheProgress(state: 'error', message: reason);
        state = state.copyWith(
          progress: Map<String, CacheProgress>.unmodifiable(next),
        );
        if (tempKey != track.id) {
          try {
            await _native.deleteKey(tempKey);
          } catch (_) {}
        }
      }
      KesongLog.instance.error(
        'cache',
        'cache.failed',
        message: '缓存失败：${track.title}',
        fields: <String, Object?>{
          'title': track.title,
          'ref': track.ref,
          'source': via.source.id,
          'host': Uri.tryParse(rawUrl)?.host,
          'bitrate': url.bitrate,
          'resolver': resolverName,
          'errorType': error is CacheNativeException
              ? (error.code ?? 'native')
              : error.runtimeType.toString(),
          'reason': reason,
        },
      );
      rethrow;
    } finally {
      _release();
    }
  }

  /// 暂停/取消当前正在下载的歌曲：通知原生中断连接并清掉进度提示。
  Future<void> cancelDownload(String id) async {
    if (!state.available) return;
    for (final key in <String>[id, '$id#up']) {
      try {
        await _native.cancelKey(key);
      } catch (_) {}
    }
    if (ref.mounted) _clearProgress(id);
  }

  /// 把已有缓存条目标成已下载保留（不重复下载）；条目不存在返回 null。
  Future<CacheEntry?> markDownloaded(String id) async {
    final entry = state.entries[id];
    if (entry == null) return null;
    if (entry.downloaded) return entry;
    return _saveEntry(entry.copyWith(downloaded: true));
  }

  /// 记下“本次在线升级没有拿到更好音质”（同档、失败或超时），
  Future<CacheEntry?> markUpgradeSkipped(
    String id,
    AudioQualityPreference preference,
  ) async {
    final entry = state.entries[id];
    if (entry == null) return null;
    if (entry.isUpgradeSkippedRecently(preference)) return entry;
    return _saveEntry(
      entry.copyWith(
        upgradeSkippedFor: preference.name,
        upgradeSkippedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<CacheEntry> _saveEntry(CacheEntry entry) async {
    if (!ref.mounted) return entry;
    final next = Map<String, CacheEntry>.of(state.entries)..[entry.id] = entry;
    final nextProgress = Map<String, CacheProgress>.of(state.progress)
      ..remove(entry.id);
    state = state.copyWith(
      entries: Map<String, CacheEntry>.unmodifiable(next),
      progress: Map<String, CacheProgress>.unmodifiable(nextProgress),
    );
    await _save();
    return entry;
  }

  void _clearProgress(String id) {
    if (!ref.mounted) return;
    if (!state.progress.containsKey(id)) return;
    final next = Map<String, CacheProgress>.of(state.progress)..remove(id);
    state = state.copyWith(
      progress: Map<String, CacheProgress>.unmodifiable(next),
    );
  }

  void cacheLyric(String id, String raw, {String? format}) {
    if (id.isEmpty || raw.trim().isEmpty) return;
    final normalizedFormat = normalizeLyricFormat(format);
    final entry = state.entries[id];
    if (entry == null) {
      _pendingLyrics[id] = (raw: raw, format: normalizedFormat);
      return;
    }
    if (entry.lrc == raw && entry.lyricFormat == normalizedFormat) return;
    final next = Map<String, CacheEntry>.of(state.entries)
      ..[id] = entry.copyWith(
        lrc: raw,
        lyricFormat: normalizedFormat,
        lyricV: 2,
      );
    state = state.copyWith(entries: Map<String, CacheEntry>.unmodifiable(next));
    unawaited(_save());
  }

  /// 引擎拿到真实时长后回填缺时长/缺码率的缓存条目（主要修复旧缓存标成「音频」）。
  Future<void> backfillDuration(String id, double duration) async {
    if (!ref.mounted || duration <= 1) return;
    final entry = state.entries[id];
    if (entry == null) return;
    if (entry.duration != null && entry.kbps != null) return;
    if (entry.size <= 0) return;
    final effectiveDuration = entry.duration ?? duration;
    if (effectiveDuration <= 1) return;
    final kbps = (entry.size * 8 / effectiveDuration / 1000).round();
    if (kbps <= 0) return;
    final next = Map<String, CacheEntry>.of(state.entries)
      ..[id] = entry.copyWith(duration: effectiveDuration, kbps: kbps);
    state = state.copyWith(entries: Map<String, CacheEntry>.unmodifiable(next));
    await _save();
  }

  void touch(String id) {
    final entry = state.entries[id];
    if (entry == null) return;
    final next = Map<String, CacheEntry>.of(state.entries)
      ..[id] = entry.copyWith(atime: DateTime.now().millisecondsSinceEpoch);
    state = state.copyWith(entries: Map<String, CacheEntry>.unmodifiable(next));
    unawaited(_save());
  }

  void dismissProgress(String id) {
    _retryRequests.remove(id);
    _clearProgress(id);
  }

  bool canRetryFailed(String id) => _retryRequests.containsKey(id);

  /// 重试最近一次失败的缓存请求（保留原取流地址与音质）。
  Future<void> retryFailed(String id) async {
    final req = _retryRequests[id];
    if (req == null) return;
    if (state.progress[id]?.isActive == true) return;
    KesongLog.instance.info(
      'cache',
      'cache.retry',
      message: '用户重试缓存：${req.track.title}',
      fields: <String, Object?>{
        'title': req.track.title,
        'ref': req.track.ref,
        'host': Uri.tryParse(req.url.url)?.host,
        'bitrate': req.url.bitrate,
        'resolver': req.resolverName,
      },
    );
    try {
      await cachePlaybackResult(
        track: req.track,
        url: req.url,
        via: req.via,
        resolverName: req.resolverName,
        preference: req.preference,
        downloaded: req.downloaded,
      );
    } catch (_) {
      // 失败原因已写回 progress，由缓存页显示。
    }
  }

  Future<void> remove(String id) async {
    final nextEntries = Map<String, CacheEntry>.of(state.entries)..remove(id);
    final nextProgress = Map<String, CacheProgress>.of(state.progress)
      ..remove(id);
    _pendingLyrics.remove(id);
    _retryRequests.remove(id);
    if (ref.mounted) {
      state = state.copyWith(
        entries: Map<String, CacheEntry>.unmodifiable(nextEntries),
        progress: Map<String, CacheProgress>.unmodifiable(nextProgress),
      );
    }
    await _save();
    if (state.available) {
      try {
        await _native.deleteKey(id);
        await _native.deleteKey('$id#up');
      } catch (_) {}
    }
  }

  /// 清空自动缓存：默认保留已下载歌曲，只删边听边缓存的条目。
  Future<bool> clearAutoCache() async {
    final keep = <String>[
      for (final entry in state.entries.values)
        if (entry.downloaded) entry.id,
    ];
    final hasAutoEntry = state.entries.values.any((entry) => !entry.downloaded);
    final hasAutoProgress = state.progress.keys.any(
      (id) => state.entries[id]?.downloaded != true,
    );
    if (!hasAutoEntry && !hasAutoProgress) return true;
    if (state.available) {
      try {
        await _native.clear(keepKeys: keep);
      } catch (error) {
        if (ref.mounted) {
          state = state.copyWith(
            error: error is CacheNativeException ? error.message : '清理缓存失败',
          );
        }
        return false;
      }
    }
    _clearEpoch += 1;
    _pendingLyrics.clear();
    if (ref.mounted) {
      final nextEntries = Map<String, CacheEntry>.of(state.entries)
        ..removeWhere((_, entry) => !entry.downloaded);
      final nextProgress = Map<String, CacheProgress>.of(state.progress)
        ..removeWhere((id, _) => state.entries[id]?.downloaded != true);
      state = state.copyWith(
        entries: Map<String, CacheEntry>.unmodifiable(nextEntries),
        progress: Map<String, CacheProgress>.unmodifiable(nextProgress),
        error: null,
      );
    }
    await _save();
    return true;
  }

  /// 显式批量删除条目（已下载歌曲由用户主动删除时使用）。
  Future<void> removeMany(Iterable<String> ids) async {
    for (final id in ids.toList(growable: false)) {
      await remove(id);
    }
  }

  /// 清空全部缓存（含已下载保留），仅在明确全部删除时调用。
  Future<bool> clearAll() async {
    final hadEntries = state.entries.isNotEmpty || state.progress.isNotEmpty;
    if (!hadEntries) return true;
    if (state.available) {
      try {
        await _native.clear();
      } catch (error) {
        if (ref.mounted) {
          state = state.copyWith(
            error: error is CacheNativeException ? error.message : '清空缓存失败',
          );
        }
        return false;
      }
    }
    _clearEpoch += 1;
    _pendingLyrics.clear();
    if (ref.mounted) {
      state = state.copyWith(
        entries: const <String, CacheEntry>{},
        progress: const <String, CacheProgress>{},
        error: null,
      );
    }
    await _save();
    return true;
  }

  /// 冷启动时账号喜欢可能还在加载，先读本机喜欢缓存兜底，避免误删喜欢曲。
  Future<List<Track>> _likedForPrune() async {
    final loaded = ref.read(cloudLibraryControllerProvider).likedTracks;
    if (loaded.isNotEmpty) return loaded;
    final active = ref.read(activeAccountProvider);
    final session = active.state.session;
    if (!session.isLoggedIn) return const <Track>[];
    try {
      final raw = await _store.getString(
        cloudLikedCacheKeyFor(active.sourceId),
      );
      if (raw == null || raw.isEmpty) return const <Track>[];
      final parsed = jsonDecode(raw);
      if (parsed is! Map || '${parsed['userid']}' != session.userid) {
        return const <Track>[];
      }
      final rows = parsed['tracks'];
      if (rows is! List) return const <Track>[];
      return rows
          .map(Track.fromJson)
          .whereType<Track>()
          .toList(growable: false);
    } catch (_) {
      return const <Track>[];
    }
  }

  Future<void> _pruneAfterLimitChange() async {
    await ensureReady();
    if (!ref.mounted || !state.available) return;
    await prune();
  }

  /// 超出上限只淘汰自动缓存：账号「我喜欢」优先保留、最久没听先走；
  Future<int> prune() async {
    final autoEntries = state.entries.values
        .where((entry) => !entry.downloaded)
        .toList();
    var total = autoEntries.fold<int>(0, (sum, entry) => sum + entry.size);
    if (total <= _limitBytes) return 0;
    final liked = await _likedForPrune();
    final likedRefs = liked
        .map((track) => track.ref.toLowerCase())
        .where((ref) => ref.isNotEmpty)
        .toSet();
    bool isLiked(CacheEntry entry) {
      return liked.any((track) => track.id == entry.id) ||
          (entry.track.source.id == 'kugou' &&
              likedRefs.contains(entry.track.ref.toLowerCase()));
    }

    final cold = autoEntries.where((entry) => !isLiked(entry)).toList()
      ..sort((a, b) => a.atime.compareTo(b.atime));
    final warm = autoEntries.where(isLiked).toList()
      ..sort((a, b) => a.atime.compareTo(b.atime));
    var removed = 0;
    for (final entry in <CacheEntry>[...cold, ...warm]) {
      if (total <= _limitBytes) break;
      total -= entry.size;
      removed += 1;
      await remove(entry.id);
    }
    return removed;
  }

  Future<void> _downloadCover(String id, String? cover) async {
    final raw = cover?.trim() ?? '';
    if (raw.isEmpty || !raw.startsWith('http')) return;
    final entry = state.entries[id];
    if (entry == null || entry.hasCover) return;
    try {
      final path = await _native.cacheCover(url: raw, key: id);
      if (path.isEmpty || !ref.mounted) return;
      final current = state.entries[id];
      if (current == null) return;
      final next = Map<String, CacheEntry>.of(state.entries)
        ..[id] = current.copyWith(coverPath: path);
      state = state.copyWith(
        entries: Map<String, CacheEntry>.unmodifiable(next),
      );
      await _save();
    } catch (_) {
      // 封面是锦上添花，失败不影响离线听歌。
    }
  }

  Future<void> _backfillCovers({int limit = 12}) async {
    if (!state.available) return;
    var done = 0;
    for (final entry in state.entries.values.toList()) {
      if (done >= limit) break;
      if (entry.hasCover) continue;
      final raw = entry.track.cover?.trim() ?? '';
      if (raw.isEmpty || !raw.startsWith('http')) continue;
      done += 1;
      await _downloadCover(entry.id, raw);
    }
  }

  Future<void> _save() async {
    try {
      final payload = <String, Object?>{
        for (final entry in state.entries.values) entry.id: entry.toJson(),
      };
      await _store.setString(kCacheIndexKey, jsonEncode(payload));
    } catch (_) {
      // 存不下不影响播放，最坏下次启动以原生文件为准重建。
    }
  }

  Future<void> _acquire() {
    if (_inFlight < kCacheMaxConcurrent) {
      _inFlight += 1;
      return Future<void>.value();
    }
    final waiter = Completer<void>();
    _waiting.add(waiter);
    return waiter.future;
  }

  void _release() {
    _inFlight -= 1;
    if (_waiting.isNotEmpty) {
      _inFlight += 1;
      _waiting.removeAt(0).complete();
    }
  }

  String _safeName(String key) => key.replaceAll(RegExp(r'[:/\\?%*|"<>]'), '_');

  String _extOf(String url, String format) {
    final cleanFormat = format.trim().toLowerCase();
    if (RegExp(r'^(mp3|m4a|flac|aac|ogg|wav)$').hasMatch(cleanFormat)) {
      return cleanFormat;
    }
    final clean = url.split('?').first;
    final dot = clean.lastIndexOf('.');
    if (dot >= 0 && dot < clean.length - 1) {
      final ext = clean.substring(dot + 1).toLowerCase();
      if (RegExp(r'^(mp3|m4a|flac|aac|ogg|wav)$').hasMatch(ext)) return ext;
    }
    return 'm4a';
  }
}
