import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state/app_settings.dart';
import 'data/community_resolvers.dart';
import 'data/kesong_http.dart';
import 'data/lyric_fallback.dart';
import 'data/music_catalog.dart';
import 'data/prefs.dart';
import 'data/source_models.dart';
import 'data/source_registry.dart';
import 'engine/kesong_player_bridge.dart';
import 'engine/playback_clock.dart';
import 'engine/player_engine.dart';
import '../library/cache_controller.dart';
import '../library/library_controller.dart';
import '../library/models/cache_models.dart';
import 'models/lyric.dart';
import 'models/quality_preference.dart';
import 'models/song_match.dart';
import 'models/track.dart';

export 'data/prefs.dart' show keyValueStoreProvider;

enum PlaybackStatus { idle, loading, playing, paused, error }

enum LyricLoadStatus { idle, loading, ready, empty, error }

enum PlayMode {
  order('顺序播放'),
  repeatAll('列表循环'),
  repeatOne('单曲循环'),
  shuffle('随机播放');

  const PlayMode(this.label);

  final String label;
}

@immutable
class SleepTimerState {
  const SleepTimerState({
    this.endAt,
    this.remaining,
    this.totalMinutes,
    this.atTrackEnd = false,
  });

  final DateTime? endAt;
  final Duration? remaining;
  final int? totalMinutes;

  /// 播完当前曲目后暂停。
  final bool atTrackEnd;
}

@immutable
class PlayerState {
  const PlayerState({
    this.track,
    this.queue = const <Track>[],
    this.index = -1,
    this.status = PlaybackStatus.idle,
    this.buffering = false,
    this.duration = 0,
    this.speed = 1.0,
    this.mode = PlayMode.order,
    this.lyricStatus = LyricLoadStatus.idle,
    this.lyric = const LyricDocument.empty(),
    this.lyricError,
    this.lyricOffset = 0,
    this.lyricShare = true,
    this.errorMessage,
    this.resolveNote,
    this.playbackSource,
    this.resolverName,
    this.playbackBitrate,
    this.playbackPreference,
    this.sleep,
    this.queueOrigin = 'normal',
  });

  static const Object _unset = Object();

  final Track? track;
  final List<Track> queue;
  final int index;
  final PlaybackStatus status;
  final bool buffering;
  final double duration;
  final double speed;
  final PlayMode mode;
  final LyricLoadStatus lyricStatus;
  final LyricDocument lyric;
  final String? lyricError;
  final double lyricOffset;
  final bool lyricShare;
  final String? errorMessage;
  final String? resolveNote;

  /// 实际出声的音源：可能因换源/社区解析与 track.source 不同。
  final MusicSource? playbackSource;
  final String? resolverName;

  /// 实际播放码率（来自接口/文件探测）与取流时用的音质偏好，用于播放页如实标注。
  final int? playbackBitrate;
  final AudioQualityPreference? playbackPreference;
  final SleepTimerState? sleep;

  /// 当前队列来源：'normal' 普通列表，'fm' 私人 FM（由 FM 控制器续队列）。
  final String queueOrigin;

  bool get hasTrack => track != null;
  bool get isPlaying => status == PlaybackStatus.playing;
  bool get isLoading => status == PlaybackStatus.loading;

  PlayerState copyWith({
    Object? track = _unset,
    List<Track>? queue,
    int? index,
    PlaybackStatus? status,
    bool? buffering,
    double? duration,
    double? speed,
    PlayMode? mode,
    LyricLoadStatus? lyricStatus,
    LyricDocument? lyric,
    Object? lyricError = _unset,
    double? lyricOffset,
    bool? lyricShare,
    Object? errorMessage = _unset,
    Object? resolveNote = _unset,
    Object? playbackSource = _unset,
    Object? resolverName = _unset,
    Object? playbackBitrate = _unset,
    Object? playbackPreference = _unset,
    Object? sleep = _unset,
    String? queueOrigin,
  }) {
    return PlayerState(
      track: identical(track, _unset) ? this.track : track as Track?,
      queue: queue ?? this.queue,
      index: index ?? this.index,
      status: status ?? this.status,
      buffering: buffering ?? this.buffering,
      duration: duration ?? this.duration,
      speed: speed ?? this.speed,
      mode: mode ?? this.mode,
      lyricStatus: lyricStatus ?? this.lyricStatus,
      lyric: lyric ?? this.lyric,
      lyricError: identical(lyricError, _unset)
          ? this.lyricError
          : lyricError as String?,
      lyricOffset: lyricOffset ?? this.lyricOffset,
      lyricShare: lyricShare ?? this.lyricShare,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      resolveNote: identical(resolveNote, _unset)
          ? this.resolveNote
          : resolveNote as String?,
      playbackSource: identical(playbackSource, _unset)
          ? this.playbackSource
          : playbackSource as MusicSource?,
      resolverName: identical(resolverName, _unset)
          ? this.resolverName
          : resolverName as String?,
      playbackBitrate: identical(playbackBitrate, _unset)
          ? this.playbackBitrate
          : playbackBitrate as int?,
      playbackPreference: identical(playbackPreference, _unset)
          ? this.playbackPreference
          : playbackPreference as AudioQualityPreference?,
      sleep: identical(sleep, _unset) ? this.sleep : sleep as SleepTimerState?,
      queueOrigin: queueOrigin ?? this.queueOrigin,
    );
  }
}

final playbackClockProvider = Provider<PlaybackClock>((ref) {
  final clock = PlaybackClock();
  ref.onDispose(clock.dispose);
  return clock;
});

final playerEngineProvider = Provider<PlayerEngine>((ref) {
  final engine = KesongPlayerBridge();
  ref.onDispose(engine.dispose);
  return engine;
});

/// 插件纯音源提供的社区解析器（由 PluginManager 在插件启动/停止时整体写入）。
class PluginCommunityResolversNotifier
    extends Notifier<List<CommunityResolver>> {
  @override
  List<CommunityResolver> build() => const <CommunityResolver>[];

  void setAll(List<CommunityResolver> next) {
    state = List<CommunityResolver>.unmodifiable(next);
  }

  void clear() => state = const <CommunityResolver>[];
}

final pluginCommunityResolversProvider =
    NotifierProvider<PluginCommunityResolversNotifier, List<CommunityResolver>>(
      PluginCommunityResolversNotifier.new,
    );

final communityResolversProvider = Provider<List<CommunityResolver>>((ref) {
  return ref.watch(pluginCommunityResolversProvider);
});

final lyricFallbackProvider = Provider<LyricFallbackProvider>((ref) {
  return LrcApiLyricFallback();
});

/// 插件源提供的客户端（P1 起由 PluginManager 写入；P0 先留空 map）。
class PluginSourceClientsNotifier
    extends Notifier<Map<MusicSource, MusicSourceClient>> {
  @override
  Map<MusicSource, MusicSourceClient> build() =>
      const <MusicSource, MusicSourceClient>{};

  void setAll(Map<MusicSource, MusicSourceClient> next) {
    state = Map<MusicSource, MusicSourceClient>.unmodifiable(next);
  }

  void clear() => state = const <MusicSource, MusicSourceClient>{};
}

final pluginSourceClientsProvider =
    NotifierProvider<
      PluginSourceClientsNotifier,
      Map<MusicSource, MusicSourceClient>
    >(PluginSourceClientsNotifier.new);

/// 按 SourceRegistry 的启用顺序组装插件客户端。
final sourceClientsProvider = Provider<Map<MusicSource, MusicSourceClient>>((
  ref,
) {
  final plugin = ref.watch(pluginSourceClientsProvider);
  final ordered = <MusicSource, MusicSourceClient>{};
  for (final descriptor in ref.watch(enabledSourcesProvider)) {
    final key = descriptor.source;
    final client = plugin[key];
    if (client != null) ordered[key] = client;
  }
  // 不在 registry 里的（不应出现，测试里可能直接构造）也保留，避免静默丢源。
  for (final entry in plugin.entries) {
    ordered.putIfAbsent(entry.key, () => entry.value);
  }
  return Map<MusicSource, MusicSourceClient>.unmodifiable(ordered);
});

final musicCatalogProvider = Provider<MusicCatalog>((ref) {
  return MusicCatalog(
    clients: ref.watch(sourceClientsProvider),
    resolvers: ref.watch(communityResolversProvider),
    lyricFallback: ref.watch(lyricFallbackProvider),
  );
});

final playerControllerProvider =
    NotifierProvider<PlayerController, PlayerState>(PlayerController.new);

const String _kSessionKey = 'kesong.player.session.v1';
const String _kOffsetsKey = 'kesong.lyric.offsets.v1';
const String _kLyricShareKey = 'kesong.lyric.share.v1';

class PlayerController extends Notifier<PlayerState> {
  late PlayerEngine _engine;
  late PlaybackClock _clock;
  late KeyValueStore _store;
  late LibraryController _library;
  late CacheController _cache;

  StreamSubscription<EngineEvent>? _subscription;
  Timer? _saveTimer;
  Timer? _sleepTimer;
  int _loadToken = 0;
  double _pendingStartAt = 0;

  /// 本轮播放里已经失败并自动跳过的曲目 id；成功开播或用户手动选曲时清空。
  final Set<String> _failedTrackIds = <String>{};
  Map<String, double> _offsets = <String, double>{};
  final Random _random = Random();

  PlayerClockView get clockView => PlayerClockView(_clock);
  PlaybackClock get clock => _clock;

  @override
  PlayerState build() {
    _engine = ref.read(playerEngineProvider);
    _clock = ref.read(playbackClockProvider);
    _store = ref.read(keyValueStoreProvider);
    _library = ref.read(libraryControllerProvider.notifier);
    _cache = ref.read(cacheControllerProvider.notifier);

    _subscription = _engine.events.listen(_onEngineEvent);

    ref.onDispose(() {
      _subscription?.cancel();
      _saveTimer?.cancel();
      _sleepTimer?.cancel();
    });

    unawaited(_restoreSession());
    return const PlayerState();
  }

  // MARK: - 对外操作

  Future<void> playTrack(
    Track track, {
    List<Track>? queue,
    int? index,
    String origin = 'normal',
  }) async {
    var list = (queue != null && queue.isNotEmpty)
        ? List<Track>.of(queue)
        : <Track>[track];
    var at = index ?? list.indexWhere((item) => item.id == track.id);
    if (at < 0 || at >= list.length) {
      at = list.indexWhere((item) => item.id == track.id);
      if (at < 0) {
        list = <Track>[track, ...list];
        at = 0;
      }
    }
    _failedTrackIds.clear();
    // 队列与来源必须一次写入：FM 控制器靠 queueOrigin 判断是否在播。
    state = state.copyWith(
      queue: List<Track>.unmodifiable(list),
      index: at,
      queueOrigin: origin,
    );
    await _loadAndPlay(track, startAt: 0, autoPlay: true);
  }

  Future<void> playAt(int index, {bool autoPlay = true}) async {
    if (index < 0 || index >= state.queue.length) return;
    // 手动点播/切歌重新建立一次失败记录，允许再次尝试之前失败过的曲目。
    _failedTrackIds.clear();
    await _playAt(index, autoPlay: autoPlay);
  }

  Future<void> _playAt(int index, {bool autoPlay = true}) async {
    if (index < 0 || index >= state.queue.length) return;
    final track = state.queue[index];
    state = state.copyWith(index: index);
    await _loadAndPlay(track, startAt: 0, autoPlay: autoPlay);
  }

  Future<void> toggle() async {
    if (state.track == null) return;
    if (state.status == PlaybackStatus.error) {
      await retry();
      return;
    }
    if (state.status == PlaybackStatus.playing) {
      _clock.setPlaying(false);
      state = state.copyWith(status: PlaybackStatus.paused, buffering: false);
      _stopSaveTimer();
      unawaited(_saveSession());
      try {
        await _engine.pause();
      } on PlayerEngineException catch (error) {
        _setError(error.message);
      }
    } else if (state.status == PlaybackStatus.paused) {
      // 播完停在结尾时再点播放要从头开始：原生内核在结尾状态直接 play 不会重播。
      if (state.duration > 0 && _clock.position >= state.duration - 0.5) {
        _clock.seekTo(0);
        try {
          await _engine.seek(0);
        } on PlayerEngineException catch (error) {
          _setError(error.message);
          return;
        }
      }
      _clock.setPlaying(true);
      state = state.copyWith(status: PlaybackStatus.playing);
      _startSaveTimer();
      try {
        await _engine.play();
      } on PlayerEngineException catch (error) {
        _setError(error.message);
      }
    } else if (state.status == PlaybackStatus.idle) {
      // 断点恢复出来的歌曲还没取流，点播放键按续播处理。
      await resume();
    } else if (state.status == PlaybackStatus.loading) {
      // 解析中，不打断。
    }
  }

  Future<void> pause() async {
    if (state.status == PlaybackStatus.playing) {
      await toggle();
    }
  }

  Future<void> resume() async {
    if (state.status == PlaybackStatus.paused) {
      await toggle();
    } else if (state.status == PlaybackStatus.error) {
      await retry();
    } else if (state.track != null && state.status == PlaybackStatus.idle) {
      // 从断点恢复出来的歌曲，点播放时才开始取流。
      await _loadAndPlay(
        state.track!,
        startAt: _pendingStartAt > 0 ? _pendingStartAt : _clock.position,
        autoPlay: true,
      );
    }
  }

  Future<void> seek(double seconds) async {
    if (state.track == null) return;
    final maxDuration = state.duration > 0 ? state.duration : double.infinity;
    final target = seconds.clamp(0.0, maxDuration).toDouble();
    _clock.seekTo(target);
    if (state.status == PlaybackStatus.idle) {
      _pendingStartAt = target;
      unawaited(_saveSession());
      return;
    }
    try {
      await _engine.seek(target);
    } on PlayerEngineException catch (error) {
      _setError(error.message);
    }
    unawaited(_saveSession());
  }

  Future<void> next() async {
    if (state.queue.isEmpty) return;
    if (state.queue.length == 1) {
      await seek(0);
      return;
    }
    var target = state.index + 1;
    if (state.mode == PlayMode.shuffle) {
      target = _randomShuffleIndex();
    } else if (target >= state.queue.length) {
      if (state.mode == PlayMode.order) return;
      target = 0;
    }
    await playAt(target);
  }

  Future<void> previous() async {
    if (state.queue.isEmpty) return;
    // 播过 3 秒以上：先回到本曲开头，这是主流播放器的统一习惯。
    if (_clock.position > 3) {
      await seek(0);
      return;
    }
    var target = state.index - 1;
    if (state.mode == PlayMode.shuffle) {
      target = _randomShuffleIndex();
    } else if (target < 0) {
      if (state.mode == PlayMode.order) {
        await seek(0);
        return;
      }
      target = state.queue.length - 1;
    }
    await playAt(target);
  }

  int _randomShuffleIndex() {
    if (state.queue.length <= 1) return state.index;
    var next = state.index;
    while (next == state.index) {
      next = _random.nextInt(state.queue.length);
    }
    return next;
  }

  Future<void> setSpeed(double rate) async {
    final normalized = rate.clamp(0.5, 2.0).toDouble();
    state = state.copyWith(speed: normalized);
    _clock.setRate(normalized);
    try {
      await _engine.setRate(normalized);
    } on PlayerEngineException catch (error) {
      _setError(error.message);
    }
    unawaited(_saveSession());
  }

  void cyclePlayMode() {
    final nextMode = switch (state.mode) {
      PlayMode.order => PlayMode.repeatAll,
      PlayMode.repeatAll => PlayMode.repeatOne,
      PlayMode.repeatOne => PlayMode.shuffle,
      PlayMode.shuffle => PlayMode.order,
    };
    state = state.copyWith(mode: nextMode);
    unawaited(_saveSession());
  }

  Future<void> retry() async {
    final track = state.track;
    if (track == null) return;
    _failedTrackIds.clear();
    final at = _clock.position;
    await _loadAndPlay(
      track,
      startAt: at > 0 && at < (state.duration > 0 ? state.duration : 9999)
          ? at
          : 0,
      autoPlay: true,
    );
  }

  Future<void> retryLyric() async {
    final track = state.track;
    if (track == null) return;
    await _loadLyric(track, _loadToken);
  }

  // MARK: - 歌词偏移与共享

  Future<void> nudgeLyricOffset(double delta) async {
    final track = state.track;
    if (track == null) return;
    final current = _offsets[track.id] ?? 0;
    final raw = ((current + delta) * 10).round() / 10;
    final next = raw.clamp(-10.0, 10.0).toDouble();
    if (next.abs() < 0.05) {
      _offsets.remove(track.id);
      state = state.copyWith(lyricOffset: 0);
    } else {
      _offsets[track.id] = next;
      state = state.copyWith(lyricOffset: next);
    }
    await _persistOffsets();
    await _syncLyricToNative();
  }

  Future<void> resetLyricOffset() async {
    final track = state.track;
    if (track == null) return;
    _offsets.remove(track.id);
    state = state.copyWith(lyricOffset: 0);
    await _persistOffsets();
    await _syncLyricToNative();
  }

  Future<void> setLyricShare(bool share) async {
    state = state.copyWith(lyricShare: share);
    await _store.setString(_kLyricShareKey, share ? '1' : '0');
    await _syncLyricToNative();
  }

  Future<void> _persistOffsets() async {
    await _store.setString(_kOffsetsKey, jsonEncode(_offsets));
  }

  double _offsetOf(String trackId) => _offsets[trackId] ?? 0;

  // MARK: - 睡眠定时

  void startSleepTimer(Duration duration) {
    _sleepTimer?.cancel();
    final endAt = DateTime.now().add(duration);
    state = state.copyWith(
      sleep: SleepTimerState(
        endAt: endAt,
        remaining: duration,
        totalMinutes: duration.inMinutes,
      ),
    );
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final end = state.sleep?.endAt;
      if (end == null) {
        _sleepTimer?.cancel();
        return;
      }
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero) {
        _sleepTimer?.cancel();
        _sleepTimer = null;
        state = state.copyWith(sleep: null);
        unawaited(pause());
      } else {
        state = state.copyWith(
          sleep: SleepTimerState(
            endAt: end,
            remaining: left,
            totalMinutes: state.sleep?.totalMinutes,
          ),
        );
      }
    });
  }

  void setSleepAtTrackEnd() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state = state.copyWith(sleep: const SleepTimerState(atTrackEnd: true));
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    state = state.copyWith(sleep: null);
  }

  // MARK: - 队列

  /// 往队尾追加歌曲（私人 FM 续队列用），保持当前播放与索引不变。
  void appendToQueue(List<Track> tracks) {
    if (tracks.isEmpty) return;
    final existing = state.queue.map((item) => item.id).toSet();
    final fresh = tracks.where((item) => existing.add(item.id)).toList();
    if (fresh.isEmpty) return;
    state = state.copyWith(
      queue: List<Track>.unmodifiable(<Track>[...state.queue, ...fresh]),
    );
    unawaited(_saveSession());
  }

  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= state.queue.length || index == state.index) {
      return;
    }
    final next = List<Track>.of(state.queue)..removeAt(index);
    final nextIndex = index < state.index ? state.index - 1 : state.index;
    state = state.copyWith(
      queue: List<Track>.unmodifiable(next),
      index: nextIndex,
    );
    unawaited(_saveSession());
  }

  /// 「不喜欢」的队列联动：把队列里还没播的同款曲全部移除。
  Future<bool> dismissTrack(Track track) async {
    if (state.queue.isEmpty) return false;
    bool matches(Track item) => sameTrack(item, track);
    final queue = state.queue;
    final current = state.track;
    final currentIndex = state.index.clamp(0, queue.length - 1);
    final currentIsTarget = current != null && matches(current);

    if (!currentIsTarget) {
      final kept = <Track>[];
      var nextIndex = state.index;
      for (var i = 0; i < queue.length; i++) {
        if (i == state.index) {
          nextIndex = kept.length;
          kept.add(queue[i]);
          continue;
        }
        if (matches(queue[i])) continue;
        kept.add(queue[i]);
      }
      if (kept.length == queue.length) return false;
      state = state.copyWith(
        queue: List<Track>.unmodifiable(kept),
        index: nextIndex,
      );
      unawaited(_saveSession());
      return false;
    }

    Track? candidate;
    if (state.mode == PlayMode.shuffle) {
      final others = <Track>[
        for (var i = 0; i < queue.length; i++)
          if (i != currentIndex && !matches(queue[i])) queue[i],
      ];
      if (others.isNotEmpty) candidate = others[_random.nextInt(others.length)];
    } else {
      for (var i = currentIndex + 1; i < queue.length; i++) {
        if (!matches(queue[i])) {
          candidate = queue[i];
          break;
        }
      }
      if (candidate == null && state.mode != PlayMode.order) {
        for (var i = 0; i < currentIndex; i++) {
          if (!matches(queue[i])) {
            candidate = queue[i];
            break;
          }
        }
      }
    }

    if (candidate == null) {
      // 没有别的歌可切（队列只剩它 / 顺序模式到头）：清掉其它同款，当前曲保持不动。
      final kept = <Track>[];
      var nextIndex = 0;
      for (var i = 0; i < queue.length; i++) {
        if (i == currentIndex) {
          nextIndex = kept.length;
          kept.add(queue[i]);
          continue;
        }
        if (matches(queue[i])) continue;
        kept.add(queue[i]);
      }
      if (kept.length != queue.length) {
        state = state.copyWith(
          queue: List<Track>.unmodifiable(kept),
          index: nextIndex,
        );
        unawaited(_saveSession());
      }
      return false;
    }

    final nextTrack = candidate;
    final kept = <Track>[];
    var targetIndex = -1;
    for (var i = 0; i < queue.length; i++) {
      final item = queue[i];
      if (i == currentIndex || matches(item)) continue;
      if (targetIndex < 0 && item.id == nextTrack.id) targetIndex = kept.length;
      kept.add(item);
    }
    if (targetIndex < 0) return false;
    state = state.copyWith(
      queue: List<Track>.unmodifiable(kept),
      index: targetIndex,
    );
    await playAt(targetIndex);
    return true;
  }

  /// 下一首播放：已在本曲之后就不重复插；已在队列别处就挪到当前曲后面。
  bool playNext(Track track) {
    if (state.track == null || state.index < 0) {
      state = state.copyWith(
        queue: List<Track>.unmodifiable(<Track>[track]),
        index: 0,
        queueOrigin: 'normal',
      );
      unawaited(_loadAndPlay(track, startAt: 0, autoPlay: true));
      return true;
    }
    final list = List<Track>.of(state.queue);
    final existing = list.indexWhere((item) => item.id == track.id);
    if (existing >= 0 && existing == state.index) return false;
    var current = state.index;
    if (existing >= 0) {
      list.removeAt(existing);
      if (existing < current) current--;
    }
    final insertAt = current < 0 ? 0 : (current + 1).clamp(0, list.length);
    list.insert(insertAt, track);
    // 保留原队列来源：私人 FM 里插一首歌不该把 FM 关掉。
    state = state.copyWith(
      queue: List<Track>.unmodifiable(list),
      index: current,
    );
    unawaited(_saveSession());
    return true;
  }

  /// 加入队尾；已经在队列里就不重复添加。
  bool addToQueue(Track track) {
    if (state.queue.any((item) => item.id == track.id)) return false;
    state = state.copyWith(
      queue: List<Track>.unmodifiable(<Track>[...state.queue, track]),
    );
    unawaited(_saveSession());
    return true;
  }

  /// 拖拽排序：把 oldIndex 的歌挪到最终位置 newIndex（0..length-1）。
  bool reorderQueue(int oldIndex, int newIndex) {
    final length = state.queue.length;
    if (oldIndex < 0 || oldIndex >= length) return false;
    final target = newIndex.clamp(0, length - 1);
    if (target == oldIndex) return false;
    final list = List<Track>.of(state.queue);
    final moved = list.removeAt(oldIndex);
    list.insert(target, moved);
    var nextIndex = state.index;
    final currentTrack = state.track;
    if (currentTrack != null) {
      final found = list.indexWhere((item) => item.id == currentTrack.id);
      if (found >= 0) nextIndex = found;
    }
    state = state.copyWith(
      queue: List<Track>.unmodifiable(list),
      index: nextIndex,
    );
    unawaited(_saveSession());
    return true;
  }

  /// 清空待播（当前曲之后的全部）；返回清掉的歌曲数。
  int clearUpcoming() {
    if (state.queue.isEmpty) return 0;
    if (state.index < 0) {
      final removed = state.queue.length;
      state = state.copyWith(
        queue: const <Track>[],
        index: -1,
        queueOrigin: 'normal',
      );
      unawaited(_saveSession());
      return removed;
    }
    final removed = state.queue.length - (state.index + 1);
    if (removed <= 0) return 0;
    state = state.copyWith(
      queue: List<Track>.unmodifiable(state.queue.sublist(0, state.index + 1)),
      queueOrigin: 'normal',
    );
    unawaited(_saveSession());
    return removed;
  }

  /// 不切歌、手动把某首歌取流并离线缓存（歌曲更多菜单里的「离线缓存」）。
  Future<void> cacheTrackOffline(Track track) async {
    await _cache.ensureReady();
    if (_cache.entryFor(track.id) != null) return;
    final preference = ref.read(appSettingsProvider).qualityPreference;
    final resolved = await ref
        .read(musicCatalogProvider)
        .resolve(track, preference: preference);
    await _cache.cachePlayback(
      track: track,
      url: resolved.url,
      via: resolved.via,
      resolverName: resolved.resolverName,
      preference: preference,
    );
  }

  // MARK: - 内部加载

  Future<void> _loadAndPlay(
    Track track, {
    required double startAt,
    required bool autoPlay,
  }) async {
    final token = ++_loadToken;
    _pendingStartAt = startAt;
    _stopSaveTimer();
    _clock.reset(position: startAt);
    _clock.setRate(state.speed);
    state = state.copyWith(
      track: track,
      status: PlaybackStatus.loading,
      buffering: false,
      duration: track.duration ?? 0,
      lyricStatus: LyricLoadStatus.loading,
      lyric: const LyricDocument.empty(),
      lyricError: null,
      lyricOffset: _offsetOf(track.id),
      errorMessage: null,
      resolveNote: null,
      playbackSource: null,
      resolverName: null,
      playbackBitrate: null,
      playbackPreference: ref.read(appSettingsProvider).qualityPreference,
    );
    unawaited(_saveSession());

    await _cache.ensureReady();
    if (token != _loadToken) return;
    final preference =
        state.playbackPreference ??
        ref.read(appSettingsProvider).qualityPreference;
    final cached = _cache.entryFor(track.id);
    if (cached != null && cached.file.isNotEmpty) {
      final cachedBitrate = _cachedBitrateOf(cached);
      final cachedRank = qualityRankForBitrate(cachedBitrate);
      // 用户要更高音质而缓存只是低档时，先试在线升级；在线失败再回放缓存。
      final shouldUpgrade =
          preference != AudioQualityPreference.standard &&
          cachedRank < preference.expectedRank &&
          cached.upgradeSkippedFor != preference.name;
      if (!shouldUpgrade) {
        final playedLocal = await _tryPlayCached(
          track: track,
          entry: cached,
          token: token,
          startAt: startAt,
          autoPlay: autoPlay,
        );
        if (playedLocal) return;
        if (token != _loadToken) return;
      }
    }

    // 取流与歌词并行，谁先回来谁先用，互不阻塞。
    final lyricFuture = _loadLyric(track, token);

    ResolvedPlay resolved;
    try {
      resolved = await ref
          .read(musicCatalogProvider)
          .resolve(track, preference: preference);
    } on SourceException catch (error) {
      if (token != _loadToken) return;
      if (cached != null &&
          cached.file.isNotEmpty &&
          await _tryPlayCached(
            track: track,
            entry: cached,
            token: token,
            startAt: startAt,
            autoPlay: autoPlay,
          )) {
        return;
      }
      if (token != _loadToken) return;
      state = state.copyWith(
        resolveNote: error.trace.isNotEmpty
            ? error.trace.join('\n')
            : error.message,
      );
      await _handlePlaybackFailure(error.message, token: token);
      await lyricFuture;
      return;
    } on KesongHttpException catch (error) {
      if (token != _loadToken) return;
      if (cached != null &&
          cached.file.isNotEmpty &&
          await _tryPlayCached(
            track: track,
            entry: cached,
            token: token,
            startAt: startAt,
            autoPlay: autoPlay,
          )) {
        return;
      }
      if (token != _loadToken) return;
      await _handlePlaybackFailure(error.message, token: token);
      await lyricFuture;
      return;
    } catch (error) {
      if (token != _loadToken) return;
      if (cached != null &&
          cached.file.isNotEmpty &&
          await _tryPlayCached(
            track: track,
            entry: cached,
            token: token,
            startAt: startAt,
            autoPlay: autoPlay,
          )) {
        return;
      }
      if (token != _loadToken) return;
      await _handlePlaybackFailure('取流失败：$error', token: token);
      await lyricFuture;
      return;
    }
    if (token != _loadToken) return;
    final playUrl = resolved.url;
    final activeSource = resolved.via.source;
    String? resolverName = resolved.resolverName;

    try {
      await _engine.load(
        LoadRequest(
          url: playUrl.url,
          title: track.title,
          artist: track.artist,
          album: track.album ?? '',
          cover: track.cover ?? '',
          duration: state.duration,
          headers: playUrl.headers,
          rate: state.speed,
        ),
      );
      if (token != _loadToken) return;
      if (startAt > 0) {
        await _engine.seek(startAt);
        _clock.seekTo(startAt);
      }
      if (autoPlay) {
        _clock.setPlaying(true);
        state = state.copyWith(
          status: PlaybackStatus.playing,
          errorMessage: null,
          resolveNote: resolved.trace.join(' · '),
          playbackSource: activeSource,
          resolverName: resolverName,
          playbackBitrate: playUrl.bitrate,
          playbackPreference: preference,
        );
        _startSaveTimer();
        await _engine.play();
      } else {
        state = state.copyWith(
          status: PlaybackStatus.paused,
          resolveNote: resolved.trace.join(' · '),
          playbackSource: activeSource,
          resolverName: resolverName,
          playbackBitrate: playUrl.bitrate,
          playbackPreference: preference,
        );
      }
      if (token == _loadToken) _failedTrackIds.clear();
      _library.touchRecent(track);
      // 边听边自动缓存，失败不在播放页打扰；换源/更高音质会在后台重下再替换。
      unawaited(
        _cache.cachePlayback(
          track: track,
          url: resolved.url,
          via: resolved.via,
          resolverName: resolverName,
          preference: preference,
        ),
      );
    } on PlayerEngineException catch (error) {
      if (token != _loadToken) return;
      await _handlePlaybackFailure(error.message, token: token);
    } catch (error) {
      if (token != _loadToken) return;
      await _handlePlaybackFailure('播放失败：$error', token: token);
    }
    await lyricFuture;
    // 原生 load 会清空旧歌的歌词时间轴（iOS 在 loadTrack 里重置 lyricRows。
    if (token == _loadToken) await _syncLyricToNative();
    // 换源后主源没有可用歌词时，再用实际出声的音源补一次。
    if (token == _loadToken &&
        activeSource != track.source &&
        state.lyricStatus != LyricLoadStatus.ready) {
      await _loadLyric(track, token, via: resolved.via);
    }
  }

  int? _cachedBitrateOf(CacheEntry entry) =>
      entry.bitrate ?? (entry.kbps != null ? entry.kbps! * 1000 : null);

  Future<bool> _tryPlayCached({
    required Track track,
    required CacheEntry entry,
    required int token,
    required double startAt,
    required bool autoPlay,
  }) async {
    try {
      await _engine.load(
        LoadRequest(
          url: Uri.file(entry.file).toString(),
          title: track.title,
          artist: track.artist,
          album: track.album ?? '',
          cover: entry.coverPath ?? track.cover ?? '',
          duration: state.duration,
          rate: state.speed,
        ),
      );
      if (token != _loadToken) return true;
      if (startAt > 0) {
        await _engine.seek(startAt);
        _clock.seekTo(startAt);
      }
      final source = MusicSource.fromId(entry.viaSource);
      final cachedBitrate = _cachedBitrateOf(entry);
      final cachedPreference = ref.read(appSettingsProvider).qualityPreference;
      if (autoPlay) {
        _clock.setPlaying(true);
        state = state.copyWith(
          status: PlaybackStatus.playing,
          errorMessage: null,
          resolveNote: '离线缓存 · ${entry.qualityLabel}',
          playbackSource: source,
          resolverName: '离线缓存',
          playbackBitrate: cachedBitrate,
          playbackPreference: cachedPreference,
        );
        _startSaveTimer();
        await _engine.play();
      } else {
        state = state.copyWith(
          status: PlaybackStatus.paused,
          resolveNote: '离线缓存 · ${entry.qualityLabel}',
          playbackSource: source,
          resolverName: '离线缓存',
          playbackBitrate: cachedBitrate,
          playbackPreference: cachedPreference,
        );
      }
      if (token == _loadToken) _failedTrackIds.clear();
      _cache.touch(entry.id);
      _library.touchRecent(track);
      final rawLrc = entry.lrc?.trim() ?? '';
      if (rawLrc.isNotEmpty) {
        final doc = parseLyric(rawLrc);
        if (!doc.isEmpty) {
          state = state.copyWith(
            lyricStatus: LyricLoadStatus.ready,
            lyric: doc,
            lyricError: null,
          );
          await _syncLyricToNative();
          return true;
        }
      }
      unawaited(_loadLyric(track, token));
      return true;
    } catch (_) {
      // 缓存文件可能被系统清理或损坏：删掉坏条目，回落在线取流。
      await _cache.remove(entry.id);
      return false;
    }
  }

  Future<void> _loadLyric(Track track, int token, {Track? via}) async {
    if (state.track?.id != track.id) return;
    state = state.copyWith(
      lyricStatus: LyricLoadStatus.loading,
      lyric: const LyricDocument.empty(),
      lyricError: null,
    );
    try {
      final fetch = await ref
          .read(musicCatalogProvider)
          .resolveLyric(track, via: via);
      if (token != _loadToken || state.track?.id != track.id) return;
      if (fetch == null) {
        state = state.copyWith(lyricStatus: LyricLoadStatus.empty);
        await _syncLyricToNative();
        return;
      }
      _cache.cacheLyric(track.id, fetch.raw);
      final doc = parseLyric(fetch.raw);
      if (doc.isEmpty) {
        state = state.copyWith(lyricStatus: LyricLoadStatus.empty);
      } else {
        state = state.copyWith(
          lyricStatus: LyricLoadStatus.ready,
          lyric: doc,
          lyricError: null,
        );
      }
    } on SourceException catch (error) {
      if (token != _loadToken || state.track?.id != track.id) return;
      state = state.copyWith(
        lyricStatus: LyricLoadStatus.error,
        lyric: const LyricDocument.empty(),
        lyricError: error.message,
      );
    } on KesongHttpException catch (error) {
      if (token != _loadToken || state.track?.id != track.id) return;
      state = state.copyWith(
        lyricStatus: LyricLoadStatus.error,
        lyricError: error.message,
      );
    } catch (error) {
      if (token != _loadToken || state.track?.id != track.id) return;
      state = state.copyWith(
        lyricStatus: LyricLoadStatus.error,
        lyricError: '歌词加载失败：$error',
      );
    }
    await _syncLyricToNative();
  }

  Future<void> _syncLyricToNative() async {
    if (state.track == null) return;
    try {
      await _engine.setLyricCues(
        cuesFromLyric(state.lyric),
        offset: state.lyricOffset,
        share: state.lyricShare,
      );
    } catch (_) {
      // 原生侧不可用时不影响 App 内歌词。
    }
  }

  /// 从失败曲目出发找一个本轮还没失败过的下一首；没有则返回 null。
  int? _nextAutoSkipIndex(Track failed) {
    _failedTrackIds.add(failed.id);
    final queue = state.queue;
    if (queue.length <= 1) return null;
    final current = state.index;
    if (current < 0 || current >= queue.length) return null;
    if (state.mode == PlayMode.shuffle) {
      final candidates = <int>[];
      for (var i = 0; i < queue.length; i++) {
        if (!_failedTrackIds.contains(queue[i].id)) candidates.add(i);
      }
      if (candidates.isEmpty) return null;
      return candidates[_random.nextInt(candidates.length)];
    }
    // 顺序 / 单曲循环失败时往后跳但不绕回；列表循环允许绕回，但仍避开本轮失败过的曲目。
    final wrap = state.mode == PlayMode.repeatAll;
    for (var offset = 1; offset < queue.length; offset++) {
      var index = current + offset;
      if (index >= queue.length) {
        if (!wrap) break;
        index %= queue.length;
      }
      if (!_failedTrackIds.contains(queue[index].id)) return index;
    }
    return null;
  }

  /// 取流/播放失败：队列里还有没失败过的下一首就自动跳过，全部失败才停在错误态。
  Future<void> _handlePlaybackFailure(String message, {int? token}) async {
    if (token != null && token != _loadToken) return;
    _clock.setPlaying(false);
    _stopSaveTimer();
    final failed = state.track;
    final nextIndex = failed == null ? null : _nextAutoSkipIndex(failed);
    if (nextIndex != null) {
      state = state.copyWith(
        index: nextIndex,
        status: PlaybackStatus.loading,
        buffering: false,
        errorMessage: null,
        resolveNote: null,
      );
      await _loadAndPlay(state.queue[nextIndex], startAt: 0, autoPlay: true);
      return;
    }
    _setError(message);
  }

  void _setError(String message) {
    _clock.setPlaying(false);
    _stopSaveTimer();
    state = state.copyWith(
      status: PlaybackStatus.error,
      buffering: false,
      errorMessage: message,
    );
  }

  // MARK: - 原生事件

  void _onEngineEvent(EngineEvent event) {
    switch (event) {
      case EngineStateEvent():
        _handleStateEvent(event);
      case EngineTimeEvent():
        _clock.syncPosition(event.position, duration: event.duration);
        if (event.duration > 0 &&
            (state.duration <= 0 ||
                (state.duration - event.duration).abs() > 0.8)) {
          state = state.copyWith(duration: event.duration);
        }
      case EngineBufferingEvent():
        if (state.buffering != event.buffering) {
          state = state.copyWith(buffering: event.buffering);
        }
      case EngineEndedEvent():
        unawaited(_handleEnded());
      case EngineRemoteEvent():
        if (event.action == 'next') {
          unawaited(next());
        } else if (event.action == 'prev') {
          unawaited(previous());
        }
      case EngineInterruptionEvent():
        if (event.began) {
          if (state.status == PlaybackStatus.playing) {
            _clock.setPlaying(false);
            state = state.copyWith(status: PlaybackStatus.paused);
            _stopSaveTimer();
            unawaited(_saveSession());
          }
          _resumeAfterInterruption = event.wasPlaying;
        } else if (event.shouldResume && _resumeAfterInterruption) {
          _resumeAfterInterruption = false;
          if (state.status == PlaybackStatus.paused) {
            unawaited(toggle());
          }
        }
    }
  }

  bool _resumeAfterInterruption = false;

  void _handleStateEvent(EngineStateEvent event) {
    switch (event.state) {
      case 'ready':
        if (event.duration != null &&
            event.duration! > 0 &&
            (state.duration - event.duration!).abs() > 0.3) {
          state = state.copyWith(duration: event.duration);
        }
        _clock.setDuration(event.duration ?? state.duration);
      case 'playing':
        _clock.setPlaying(true);
        if (state.status != PlaybackStatus.playing) {
          state = state.copyWith(status: PlaybackStatus.playing);
        }
      case 'paused':
        _clock.setPlaying(false);
        if (state.status == PlaybackStatus.playing) {
          state = state.copyWith(status: PlaybackStatus.paused);
          _stopSaveTimer();
          unawaited(_saveSession());
        }
      case 'stopped':
        _clock.setPlaying(false);
        _clock.reset();
        _stopSaveTimer();
        state = const PlayerState();
      case 'error':
        if (state.track != null && state.status != PlaybackStatus.error) {
          unawaited(_handlePlaybackFailure(event.message ?? '音频加载失败'));
        }
      case 'loading':
        break;
    }
  }

  Future<void> _handleEnded() async {
    _clock.setPlaying(false);
    if (state.sleep?.atTrackEnd == true) {
      cancelSleepTimer();
      state = state.copyWith(status: PlaybackStatus.paused);
      unawaited(seek(state.duration > 0 ? state.duration : 0));
      unawaited(_saveSession());
      return;
    }
    // 单曲循环，以及只有一首歌时的列表循环/随机播放，都是从头重播本曲。
    if (state.mode == PlayMode.repeatOne ||
        (state.queue.length == 1 && state.mode != PlayMode.order)) {
      await _restartCurrent();
      return;
    }
    if (state.queue.isEmpty) return;
    final hasNext = switch (state.mode) {
      PlayMode.order => state.index + 1 < state.queue.length,
      PlayMode.repeatAll => true,
      PlayMode.repeatOne => true,
      PlayMode.shuffle => true,
    };
    if (!hasNext) {
      state = state.copyWith(status: PlaybackStatus.paused);
      unawaited(seek(state.duration));
      unawaited(_saveSession());
      return;
    }
    await next();
  }

  /// 原生播完当前曲后从头重播（循环场景）。
  Future<void> _restartCurrent() async {
    try {
      _clock.seekTo(0);
      await _engine.seek(0);
      _clock.setPlaying(true);
      state = state.copyWith(status: PlaybackStatus.playing, buffering: false);
      _startSaveTimer();
      await _engine.play();
    } on PlayerEngineException catch (error) {
      _setError(error.message);
    }
  }

  // MARK: - 断点续播

  void _startSaveTimer() {
    _saveTimer?.cancel();
    _saveTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_saveSession());
    });
  }

  void _stopSaveTimer() {
    _saveTimer?.cancel();
    _saveTimer = null;
  }

  Future<void> _saveSession() async {
    final track = state.track;
    if (track == null) return;
    try {
      final payload = <String, Object?>{
        'track': track.toJson(),
        'queue': state.queue.map((item) => item.toJson()).toList(),
        'index': state.index,
        'position': _clock.position,
        'rate': state.speed,
        'mode': state.mode.name,
        'savedAt': DateTime.now().millisecondsSinceEpoch,
      };
      await _store.setString(_kSessionKey, jsonEncode(payload));
    } catch (_) {
      // 存不下不影响播放。
    }
  }

  Future<void> _restoreSession() async {
    try {
      final rawShare = await _store.getString(_kLyricShareKey);
      if (rawShare != null) {
        state = state.copyWith(lyricShare: rawShare == '1');
      }
      final rawOffsets = await _store.getString(_kOffsetsKey);
      if (rawOffsets != null && rawOffsets.isNotEmpty) {
        final decoded = jsonDecode(rawOffsets);
        if (decoded is Map) {
          _offsets = <String, double>{
            for (final entry in decoded.entries)
              if (entry.value is num)
                '${entry.key}': (entry.value as num).toDouble(),
          };
        }
      }
      final raw = await _store.getString(_kSessionKey);
      if (raw == null || raw.isEmpty || state.track != null) return;
      final data = jsonDecode(raw);
      if (data is! Map) return;
      final track = Track.fromJson(data['track']);
      if (track == null) return;
      final rawQueue = data['queue'];
      final queue = <Track>[];
      if (rawQueue is List) {
        for (final item in rawQueue) {
          final parsed = Track.fromJson(item);
          if (parsed != null) queue.add(parsed);
        }
      }
      if (state.track != null) return;
      final indexRaw = data['index'];
      var index = indexRaw is num ? indexRaw.toInt() : 0;
      if (queue.isEmpty) {
        queue.add(track);
        index = 0;
      }
      if (index < 0 || index >= queue.length) {
        index = queue.indexWhere((item) => item.id == track.id);
        if (index < 0) index = 0;
      }
      double savedPosition = 0;
      final posRaw = data['position'];
      if (posRaw is num) savedPosition = posRaw.toDouble();
      final duration = track.duration ?? 0;
      if (duration > 0 && savedPosition >= duration - 3) savedPosition = 0;
      if (!savedPosition.isFinite || savedPosition < 0) savedPosition = 0;

      final speedRaw = data['rate'];
      final speed = speedRaw is num ? speedRaw.toDouble().clamp(0.5, 2.0) : 1.0;
      PlayMode mode = PlayMode.order;
      for (final value in PlayMode.values) {
        if (value.name == data['mode']) mode = value;
      }
      _pendingStartAt = savedPosition;
      _clock.reset(position: savedPosition);
      _clock.setRate(speed);
      state = state.copyWith(
        track: track,
        queue: List<Track>.unmodifiable(queue),
        index: index,
        status: PlaybackStatus.idle,
        duration: track.duration ?? 0,
        speed: speed,
        mode: mode,
        lyricOffset: _offsetOf(track.id),
      );
    } catch (_) {
      // 断点数据损坏直接忽略，下次播放会重新写入。
    }
  }
}

/// 给 UI 层拿时钟的轻包装（避免把 PlaybackClock 暴露成 Riverpod 状态）。
@immutable
class PlayerClockView {
  const PlayerClockView(this.clock);

  final PlaybackClock clock;
}
