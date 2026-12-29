import 'dart:async';

import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/features/library/data/cache_native.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/engine/player_engine.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/source_descriptor.dart';
import 'package:kesong/features/player/models/search_playlist.dart';
import 'package:kesong/features/player/models/track.dart';

final Track kTrackA = Track(
  id: 'kugou:hashA',
  source: MusicSource.kugou,
  title: '稻香',
  artist: '周杰伦',
  ref: 'hashA',
  album: '魔杰座',
  duration: 223,
  quality: 'flac',
  cloudAudioId: 1001,
);

final Track kTrackB = Track(
  id: 'kugou:hashB',
  source: MusicSource.kugou,
  title: '晴天',
  artist: '周杰伦',
  ref: 'hashB',
  album: '叶惠美',
  duration: 269,
  quality: '320k',
  cloudAudioId: 1002,
);

final Track kTrackC = Track(
  id: 'kugou:hashC',
  source: MusicSource.kugou,
  title: '青花瓷',
  artist: '周杰伦',
  ref: 'hashC',
  album: '我很忙',
  duration: 239,
  quality: '128k',
  cloudAudioId: 1003,
);

final Track kQqTrackA = Track(
  id: 'qq:midA',
  source: MusicSource.qq,
  title: '稻香',
  artist: '周杰伦',
  ref: 'midA',
  album: '魔杰座',
  duration: 223,
  quality: 'flac',
);

final Track kQqTrackLive = Track(
  id: 'qq:midLive',
  source: MusicSource.qq,
  title: '稻香 (Live)',
  artist: '周杰伦',
  ref: 'midLive',
  album: '演唱会',
  duration: 240,
  quality: '320k',
);

final Track kKuwoTrackA = Track(
  id: 'kuwo:ridA',
  source: MusicSource.kuwo,
  title: '稻香',
  artist: '周杰伦',
  ref: 'ridA',
  album: '魔杰座',
  duration: 223,
  quality: '320k',
);

/// 合成一段真实格式的 KRC 文本：每个字 500ms，从 0 秒开始逐行排。
String sampleKrc(List<String> lines) {
  final buffer = StringBuffer('[id:\$00000000]\n[ti:测试]\n');
  var lineStart = 0;
  for (final line in lines) {
    final chars = line.split('');
    final lineDuration = chars.length * 500;
    buffer.write('[$lineStart,$lineDuration]');
    for (var i = 0; i < chars.length; i++) {
      buffer.write('<${i * 500},500,0>${chars[i]}');
    }
    buffer.write('\n');
    lineStart += lineDuration;
  }
  return buffer.toString();
}

class FakePlayerEngine implements PlayerEngine {
  final StreamController<EngineEvent> _events =
      StreamController<EngineEvent>.broadcast();

  final List<LoadRequest> loads = <LoadRequest>[];
  final List<LoadRequest> preloadSwitches = <LoadRequest>[];

  /// 自定义 `switchWithPreload` 行为（模拟原生预加载完成/超时/用户干预等）。
  FutureOr<SeamlessSwitchResult> Function(LoadRequest request)?
  onSwitchWithPreload;
  final List<double> seeks = <double>[];
  final List<double> rates = <double>[];
  final List<String> calls = <String>[];
  final List<List<LyricCue>> lyricCues = <List<LyricCue>>[];
  final List<double> lyricOffsets = <double>[];
  final List<bool> lyricShares = <bool>[];

  /// 当前生效的歌词时间轴。模拟 iOS `loadTrack`：加载新歌会清空旧歌歌词行，
  /// 之后必须由 Dart 侧重新下发（setLyricCues）才会恢复。
  List<LyricCue> activeLyricCues = <LyricCue>[];

  String? loadError;
  String? Function(LoadRequest request)? loadErrorFor;
  String? playError;
  String? seekError;

  @override
  Stream<EngineEvent> get events => _events.stream;

  @override
  Future<void> load(LoadRequest request) async {
    calls.add('load');
    loads.add(request);
    activeLyricCues = <LyricCue>[];
    final error = loadErrorFor?.call(request) ?? loadError;
    if (error != null) throw PlayerEngineException(error);
  }

  @override
  Future<SeamlessSwitchResult> switchWithPreload(
    LoadRequest request, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    calls.add('switchWithPreload');
    preloadSwitches.add(request);
    final handler = onSwitchWithPreload;
    if (handler != null) return handler(request);
    // 默认模拟无缝切换成功，保持歌词与播放状态不被 load 清空。
    return SeamlessSwitchResult(switched: true, position: 0, reason: '');
  }

  @override
  Future<void> play() async {
    calls.add('play');
    if (playError != null) throw PlayerEngineException(playError!);
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
  }

  @override
  Future<void> toggle() async {
    calls.add('toggle');
  }

  /// 可注入模拟流不支持 Range 等异常落点；默认返回目标位置。
  PlayerSeekOutcome Function(double target)? onSeekOutcome;

  @override
  Future<PlayerSeekOutcome> seek(double seconds) async {
    calls.add('seek');
    seeks.add(seconds);
    if (seekError != null) throw PlayerEngineException(seekError!);
    return onSeekOutcome?.call(seconds) ??
        PlayerSeekOutcome(
          target: seconds,
          position: seconds,
          finished: true,
          elapsedMs: 10,
        );
  }

  @override
  Future<void> setRate(double rate) async {
    calls.add('setRate');
    rates.add(rate);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
  }

  @override
  Future<void> setLyricCues(
    List<LyricCue> cues, {
    required double offset,
    required bool share,
  }) async {
    lyricCues.add(cues);
    lyricOffsets.add(offset);
    lyricShares.add(share);
    activeLyricCues = List<LyricCue>.of(cues);
  }

  @override
  Future<void> dispose() async {
    await _events.close();
  }

  void emit(EngineEvent event) {
    if (!_events.isClosed) _events.add(event);
  }
}

typedef SearchHandler = Future<SearchResult> Function(String keyword);
typedef PagedSearchHandler = Future<SearchResult> Function(
  String keyword,
  int page,
  int pageSize,
);
typedef ResolveHandler = Future<PlayUrl> Function(Track track);
typedef LyricHandler = Future<LyricFetch?> Function(Track track);

class FakeKugouClient extends FakeSourceClient {
  FakeKugouClient({super.onSearch, super.onResolve, super.onLyric})
    : super(MusicSource.kugou);

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final paged = onSearchPaged;
    if (paged != null) return paged(keyword, page, pageSize);
    final handler = onSearch;
    if (handler != null) return handler(keyword);
    return SearchResult(tracks: <Track>[kTrackA, kTrackB], total: 2);
  }

  @override
  Future<PlayUrl> resolve(Track track) async {
    final handler = onResolve;
    if (handler != null) return handler(track);
    return PlayUrl(
      url: 'https://example.test/${track.ref}.mp3',
      format: 'mp3',
      bitrate: 320000,
      headers: const <String, String>{'User-Agent': 'KesongTest'},
    );
  }

  @override
  Future<LyricFetch?> lyric(Track track) async {
    final handler = onLyric;
    if (handler != null) return handler(track);
    return LyricFetch(
      raw: sampleKrc(<String>['还记得你说家是唯一的城堡', '随着稻香河流继续奔跑']),
      isKrc: true,
    );
  }

  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) => resolve(track);
}

MemoryKeyValueStore newTestStore() => MemoryKeyValueStore();

/// 通用音源替身：QQ / 酷我或分页测试用。
class FakeSourceClient implements MusicSourceClient, PlaylistSourceClient {
  FakeSourceClient(
    this.source, {
    this.onSearch,
    this.onSearchPaged,
    this.onSearchPlaylists,
    this.onPublicPlaylistTracks,
    this.onResolve,
    this.onLyric,
  });

  @override
  final MusicSource source;

  SearchHandler? onSearch;
  PagedSearchHandler? onSearchPaged;
  Future<PlaylistSearchResult> Function(String keyword, int page, int pageSize)?
  onSearchPlaylists;
  Future<SearchResult> Function(
    SearchPlaylist playlist,
    int page,
    int pageSize,
  )?
  onPublicPlaylistTracks;
  ResolveHandler? onResolve;
  LyricHandler? onLyric;
  List<String> trace = <String>[];

  @override
  List<String> get resolveTrace => List<String>.unmodifiable(trace);

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final paged = onSearchPaged;
    if (paged != null) return paged(keyword, page, pageSize);
    final handler = onSearch;
    if (handler != null) return handler(keyword);
    return SearchResult(tracks: <Track>[], total: 0);
  }

  @override
  Future<PlaylistSearchResult> searchPlaylists(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final handler = onSearchPlaylists;
    if (handler != null) return handler(keyword, page, pageSize);
    return const PlaylistSearchResult(
      playlists: <SearchPlaylist>[],
      total: 0,
      hasMore: false,
    );
  }

  @override
  Future<SearchResult> getPublicPlaylistTracks(
    SearchPlaylist playlist, {
    int page = 1,
    int pageSize = 200,
  }) async {
    final handler = onPublicPlaylistTracks;
    if (handler != null) return handler(playlist, page, pageSize);
    return const SearchResult(tracks: <Track>[], total: 0, hasMore: false);
  }

  @override
  Future<PlayUrl> resolve(Track track) async {
    final handler = onResolve;
    if (handler != null) return handler(track);
    return PlayUrl(
      url: 'https://example.test/${source.id}-${track.ref}.mp3',
      format: 'mp3',
      bitrate: 320000,
      headers: const <String, String>{'User-Agent': 'KesongTest'},
    );
  }

  @override
  Future<LyricFetch?> lyric(Track track) async {
    final handler = onLyric;
    if (handler != null) return handler(track);
    return const LyricFetch(
      raw: '[00:01.00]测试歌词\n[00:04.00]第二句歌词',
      isKrc: false,
    );
  }
}

MusicCatalog buildTestCatalog({
  required MusicSourceClient kugou,
  MusicSourceClient? qq,
  MusicSourceClient? kuwo,
  MusicSourceClient? netease,
  List<CommunityResolver> resolvers = const <CommunityResolver>[],
  Duration? lowFallbackGrace,
}) {
  return MusicCatalog(
    clients: <MusicSource, MusicSourceClient>{
      MusicSource.kugou: kugou,
      MusicSource.qq: qq ?? FakeSourceClient(MusicSource.qq),
      MusicSource.kuwo: kuwo ?? FakeSourceClient(MusicSource.kuwo),
      MusicSource.netease: ?netease,
    },
    resolvers: resolvers,
    lowFallbackGrace: lowFallbackGrace ?? const Duration(seconds: 6),
  );
}

/// 内存版原生缓存内核：测试索引进度、淘汰、对账、失败与并发。
class FakeCacheNative implements CacheNative {
  bool available = true;
  String unavailableMessage = '当前系统暂未接入离线缓存内核';
  String dir = '/fake/audio';
  String coverDir = '/fake/cover';

  final Map<String, CacheFileInfo> files = <String, CacheFileInfo>{};
  final List<String> cacheCalls = <String>[];
  final List<String> coverCalls = <String>[];
  final List<String> deletedKeys = <String>[];
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  int Function(String url, String key)? onSize;
  bool Function(String url, String key)? onFail;
  Duration? delay;
  Completer<void>? gate;

  int activeDownloads = 0;
  int maxConcurrent = 0;
  bool cleared = false;
  final List<List<String>> clearKeepCalls = <List<String>>[];
  String? clearError;
  int _mtime = 1000;

  /// 取消与空间/网络探测的测试桩。
  final List<String> cancelCalls = <String>[];
  final Set<String> _activeCancelKeys = <String>{};
  final Set<String> _canceledKeys = <String>{};
  final Map<String, Completer<void>> _cancelWaiters =
      <String, Completer<void>>{};
  int freeBytes = 8 * 1024 * 1024 * 1024;
  int totalBytes = 64 * 1024 * 1024 * 1024;
  DownloadNetworkType networkTypeValue = DownloadNetworkType.wifi;

  String safeName(String key) => key.replaceAll(RegExp(r'[:/\\?%*|"<>]'), '_');

  void _guard() {
    if (!available) throw CacheNativeException(unavailableMessage);
  }

  /// 预先放入一个文件（模拟上次安装留下的文件或孤儿文件）。
  void putFile(String key, int size, {String? path}) {
    final name = safeName(key);
    files[name] = CacheFileInfo(
      name: name,
      path: path ?? '$dir/$name.m4a',
      size: size,
      mtime: _mtime++,
    );
  }

  @override
  Future<CacheStatInfo> stat() async {
    _guard();
    final bytes = files.values.fold<int>(0, (sum, file) => sum + file.size);
    return CacheStatInfo(
      bytes: bytes,
      count: files.length,
      dir: dir,
      coverDir: coverDir,
    );
  }

  @override
  Future<List<CacheFileInfo>> list() async {
    _guard();
    return files.values.toList();
  }

  @override
  Future<CacheAudioResult> cacheAudio({
    required String url,
    required String key,
    String? ext,
    Map<String, String> headers = const <String, String>{},
  }) async {
    _guard();
    cacheCalls.add('$key|$url');
    activeDownloads += 1;
    if (activeDownloads > maxConcurrent) maxConcurrent = activeDownloads;
    final waiter = Completer<void>();
    _activeCancelKeys.add(key);
    _cancelWaiters[key] = waiter;
    try {
      if (delay != null) await Future<void>.delayed(delay!);
      if (gate != null) {
        await Future.any(<Future<void>>[gate!.future, waiter.future]);
      }
      if (delay != null || gate != null) {
        if (_canceledKeys.remove(key) || waiter.isCompleted) {
          throw const CacheNativeException('下载已取消', code: 'canceled');
        }
      }
      if (_canceledKeys.remove(key)) {
        throw const CacheNativeException('下载已取消', code: 'canceled');
      }
      if (onFail?.call(url, key) == true) {
        throw const CacheNativeException('模拟下载失败');
      }
      final size = onSize?.call(url, key) ?? 1024 * 1024;
      if (size <= 0) throw const CacheNativeException('下载到的文件是空的');
      final name = safeName(key);
      final path = '$dir/$name.m4a';
      files[name] = CacheFileInfo(
        name: name,
        path: path,
        size: size,
        mtime: _mtime++,
      );
      return CacheAudioResult(path: path, size: size);
    } finally {
      activeDownloads -= 1;
      _activeCancelKeys.remove(key);
      _cancelWaiters.remove(key);
      _canceledKeys.remove(key);
    }
  }

  @override
  Future<void> cancelKey(String key) async {
    cancelCalls.add(key);
    _canceledKeys.add(key);
    final waiter = _cancelWaiters[key];
    if (waiter != null && !waiter.isCompleted) waiter.complete();
  }

  @override
  Future<CacheStorageInfo> storage() async {
    _guard();
    return CacheStorageInfo(freeBytes: freeBytes, totalBytes: totalBytes);
  }

  @override
  Future<DownloadNetworkType> networkType() async {
    _guard();
    return networkTypeValue;
  }

  @override
  Future<String> promote({required String from, required String to}) async {
    _guard();
    final fromName = safeName(from);
    final toName = safeName(to);
    final old = files.remove(fromName);
    if (old == null) throw const CacheNativeException('没找到临时文件');
    final path = '$dir/$toName.m4a';
    files[toName] = CacheFileInfo(
      name: toName,
      path: path,
      size: old.size,
      mtime: _mtime++,
    );
    return path;
  }

  @override
  Future<void> deleteKey(String key) async {
    _guard();
    final name = safeName(key);
    deletedKeys.add(name);
    files.remove(name);
  }

  @override
  Future<void> clear({List<String> keepKeys = const <String>[]}) async {
    _guard();
    if (clearError != null) throw CacheNativeException(clearError!);
    clearKeepCalls.add(List<String>.of(keepKeys));
    if (keepKeys.isEmpty) {
      files.clear();
    } else {
      final keep = keepKeys.map(safeName).toSet();
      files.removeWhere((name, _) => !keep.contains(name));
    }
    cleared = true;
  }

  @override
  Future<String> cacheCover({required String url, required String key}) async {
    _guard();
    coverCalls.add('$key|$url');
    if (url.contains('bad-cover')) {
      throw const CacheNativeException('返回的不是图片');
    }
    return '$coverDir/${safeName(key)}.jpg';
  }

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  void emitProgress(String key, int received, int total) {
    _events.add(<String, dynamic>{
      'key': key,
      'state': 'progress',
      'received': received,
      'total': total,
    });
  }
}

/// 测试里模拟「酷狗 / QQ / 酷我」官方插件已注册的三个来源描述符。
List<SourceDescriptor> testSourceDescriptors() => <SourceDescriptor>[
  SourceDescriptor(
    id: 'kugou',
    name: '酷狗',
    shortName: '酷狗',
    color: KesongSourceColors.kugou,
    capabilities: const <String>{'search@1', 'playback.audio@1'},
    order: 10,
  ),
  SourceDescriptor(
    id: 'qq',
    name: 'QQ 音乐',
    shortName: 'QQ',
    color: KesongSourceColors.qq,
    capabilities: const <String>{'search@1', 'playback.audio@1'},
    order: 20,
  ),
  SourceDescriptor(
    id: 'kuwo',
    name: '酷我',
    shortName: '酷我',
    color: KesongSourceColors.kuwo,
    capabilities: const <String>{'search@1', 'playback.audio@1'},
    order: 30,
  ),
];
