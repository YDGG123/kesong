import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../account/active_account.dart';
import '../account/cloud_library_controller.dart';
import '../player/data/prefs.dart';
import '../player/models/quality_preference.dart';
import '../player/models/track.dart';
import 'data/cache_native.dart';
import 'models/cache_models.dart';

const String kCacheIndexKey = 'kesong.cache.v1';
const int kDefaultCacheLimitBytes = 2 * 1024 * 1024 * 1024;

/// 当前取流规则版本，写进缓存条目；旧版本（没有 rv 或 rv 更小）的酷狗高品/无损。
const int kCacheResolveRev = 2;
const int kCacheMaxConcurrent = 2;

final cacheNativeProvider = Provider<CacheNative>((ref) {
  final native = KesongCacheNative();
  ref.onDispose(native.dispose);
  return native;
});

/// 缓存上限（默认 2GB），测试可以覆盖成小值来验证淘汰。
final cacheLimitBytesProvider = Provider<int>((_) => kDefaultCacheLimitBytes);

final cacheControllerProvider = NotifierProvider<CacheController, CacheState>(
  CacheController.new,
);

class CacheController extends Notifier<CacheState> {
  late CacheNative _native;
  late KeyValueStore _store;
  late int _limitBytes;
  Future<void>? _indexFuture;
  StreamSubscription<Map<String, dynamic>>? _events;
  final Map<String, String> _pendingLyrics = <String, String>{};

  int _inFlight = 0;
  final List<Completer<void>> _waiting = <Completer<void>>[];

  @override
  CacheState build() {
    _native = ref.read(cacheNativeProvider);
    _store = ref.read(keyValueStoreProvider);
    _limitBytes = ref.read(cacheLimitBytesProvider);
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
    // 旧版本把搜索接口的 Audioid（Scid）误当 album_audio_id，酷狗高品/无损缓存。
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
    await ensureReady();
    if (!ref.mounted || !state.available) return;
    final rawUrl = url.url.trim();
    if (!rawUrl.startsWith('http')) return;
    final existing = state.entries[track.id];
    if (existing != null &&
        existing.viaSource == via.source.id &&
        existing.viaResolver == resolverName &&
        (existing.bitrate ?? 0) >= (url.bitrate ?? 0) &&
        existing.size > 0) {
      return;
    }
    final active = state.progress[track.id];
    if (active != null && active.isActive) return;

    state = state.copyWith(
      progress: Map<String, CacheProgress>.unmodifiable(<String, CacheProgress>{
        ...state.progress,
        track.id: const CacheProgress(state: 'queued'),
      }),
    );
    await _acquire();
    var tempKey = track.id;
    try {
      if (!ref.mounted) return;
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
      if (result.size <= 0) {
        throw const CacheNativeException('下载到的文件是空的');
      }
      if (existing != null && result.size <= existing.size * 1.03) {
        // 新版本没明显更好：不把好文件替成差的；但记下这次已经试过升级。
        try {
          await _native.deleteKey(tempKey);
        } catch (_) {}
        if (!ref.mounted) return;
        if (state.entries[track.id]?.id == existing.id) {
          final nextEntries = Map<String, CacheEntry>.of(state.entries)
            ..[track.id] = existing.copyWith(
              upgradeSkippedFor: preference?.name,
            );
          final nextProgress = Map<String, CacheProgress>.of(state.progress)
            ..remove(track.id);
          state = state.copyWith(
            entries: Map<String, CacheEntry>.unmodifiable(nextEntries),
            progress: Map<String, CacheProgress>.unmodifiable(nextProgress),
          );
          await _save();
        } else {
          _clearProgress(track.id);
        }
        return;
      }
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
      if (!ref.mounted) return;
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
        lrc: existing?.lrc ?? pending,
        lyricV: existing?.lyricV ?? (pending != null ? 2 : null),
        bitrate: url.bitrate,
        resolveRev: kCacheResolveRev,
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
      await prune();
      unawaited(_downloadCover(track.id, track.cover));
    } catch (error) {
      if (!ref.mounted) return;
      final next = Map<String, CacheProgress>.of(state.progress);
      next[track.id] = CacheProgress(
        state: 'error',
        message: error is CacheNativeException ? error.message : '缓存失败',
      );
      state = state.copyWith(
        progress: Map<String, CacheProgress>.unmodifiable(next),
      );
      if (tempKey != track.id) {
        try {
          await _native.deleteKey(tempKey);
        } catch (_) {}
      }
    } finally {
      _release();
    }
  }

  void _clearProgress(String id) {
    if (!ref.mounted) return;
    if (!state.progress.containsKey(id)) return;
    final next = Map<String, CacheProgress>.of(state.progress)..remove(id);
    state = state.copyWith(
      progress: Map<String, CacheProgress>.unmodifiable(next),
    );
  }

  void cacheLyric(String id, String raw) {
    if (id.isEmpty || raw.trim().isEmpty) return;
    final entry = state.entries[id];
    if (entry == null) {
      _pendingLyrics[id] = raw;
      return;
    }
    if (entry.lrc == raw) return;
    final next = Map<String, CacheEntry>.of(state.entries)
      ..[id] = entry.copyWith(lrc: raw, lyricV: 2);
    state = state.copyWith(entries: Map<String, CacheEntry>.unmodifiable(next));
    unawaited(_save());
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
    _clearProgress(id);
  }

  Future<void> remove(String id) async {
    final nextEntries = Map<String, CacheEntry>.of(state.entries)..remove(id);
    final nextProgress = Map<String, CacheProgress>.of(state.progress)
      ..remove(id);
    _pendingLyrics.remove(id);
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

  /// 超出上限淘汰：账号「我喜欢」优先保留、最久没听先走；只剩喜欢还超才动喜欢。
  Future<int> prune() async {
    var total = state.totalBytes;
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

    final all = state.entries.values.toList();
    final cold = all.where((entry) => !isLiked(entry)).toList()
      ..sort((a, b) => a.atime.compareTo(b.atime));
    final warm = all.where(isLiked).toList()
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
