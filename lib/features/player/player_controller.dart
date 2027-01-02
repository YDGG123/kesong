import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state/app_lifecycle.dart';
import '../../app/state/app_settings.dart';
import '../../core/diagnostics/kesong_log.dart';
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
import '../account/non_vip_official_policy.dart';
import '../account/source_membership.dart';
import '../library/cache_controller.dart';
import '../library/library_controller.dart';
import '../library/models/cache_models.dart';
import '../plugins/capabilities/plugin_upstream_throttle.dart';
import '../local_music/data/local_cover_fallback.dart';
import '../local_music/data/local_music_native.dart';
import '../local_music/data/local_music_paths.dart';
import '../local_music/data/local_music_tags.dart';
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

/// 导出前准备缓存的结果：返回可用条目与降级/复用旧缓存的说明。
@immutable
class ExportPreparation {
  const ExportPreparation({required this.entry, this.note});

  final CacheEntry entry;
  final String? note;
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
    this.qualityOrigin = PlaybackQualityOrigin.global,
    this.pinnedQuality = const <String, AudioQualityPreference>{},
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

  /// 本次加载实际采用的音质来源（全局 / 搜索覆盖 / 单曲指定），播放页来源标签用。
  final PlaybackQualityOrigin qualityOrigin;

  /// 当前搜索队列里按曲目 id 保存的单曲指定档位；切到非搜索队列时清空。
  final Map<String, AudioQualityPreference> pinnedQuality;
  final SleepTimerState? sleep;

  /// 当前队列来源：'normal' 普通列表、'fm' 私人 FM（由 FM 控制器续队列）、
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
    PlaybackQualityOrigin? qualityOrigin,
    Map<String, AudioQualityPreference>? pinnedQuality,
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
      qualityOrigin: qualityOrigin ?? this.qualityOrigin,
      pinnedQuality: pinnedQuality ?? this.pinnedQuality,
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

/// 本地曲目内嵌/同目录 lrc 歌词读取器（测试可覆盖为假实现）。
final localLyricReaderProvider = Provider<Future<String?> Function(String)>((
  ref,
) {
  final service = LocalMusicTagService();
  return service.readLyric;
});

/// iOS 系统音乐资料库曲目歌词读取器（按 ipod-library:// 路径取 persistentId
final localLibraryLyricReaderProvider =
    Provider<Future<String?> Function(String)>((ref) {
      final native = LocalMusicNative();
      return (path) async {
        final id = libraryPersistentIdFromPath(path);
        if (id == null) return null;
        return native.libraryLyric(id);
      };
    });

final playbackRetryDelayProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 350),
);

/// 起播看门狗：取流成功交给内核后，若这么久仍没有真实播放进度（iOS 的
final playbackStartupTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 10),
);

/// 播放中缓冲看门狗：已经起播后若持续缓冲这么久都没有恢复推进，
final playbackBufferingStallTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 15),
);

/// 播放中缓冲仍失败时的原地重试间隔；只重试当前曲，不会自动跳下一首。
final playbackBufferingRetryDelaysProvider = Provider<List<Duration>>(
  (ref) => const <Duration>[
    Duration(seconds: 3),
    Duration(seconds: 8),
    Duration(seconds: 15),
  ],
);

/// 当前曲剩余多少秒时开始提前预取下一首，保证 18 秒竞速预算在切歌前跑完。
const Duration _kNextTrackPrefetchLead = Duration(seconds: 30);

class _NextTrackPrefetch {
  _NextTrackPrefetch({
    required this.track,
    required this.queueIndex,
    required this.preference,
    required this.attemptId,
  });

  final Track track;
  final int queueIndex;
  final AudioQualityPreference preference;
  final String attemptId;

  late final Future<ResolvedPlay> future;
  ResolvedPlay? resolved;
  Object? failure;
  StackTrace? failureStack;
  bool finished = false;
  ResolvedPlay? officialFallback;
  final Completer<ResolvedPlay> _officialFallbackReady =
      Completer<ResolvedPlay>();

  void start(Future<ResolvedPlay> pending) {
    future = pending;
    // 提前挂上监听：即使预取结果最终被丢弃，也不会变成未处理异常。
    pending.then(
      (value) {
        resolved = value;
        finished = true;
      },
      onError: (Object error, StackTrace stack) {
        failure = error;
        failureStack = stack;
        finished = true;
      },
    );
  }

  void noteOfficialFallback(ResolvedPlay play) {
    if (officialFallback != null) return;
    officialFallback = play;
    if (!_officialFallbackReady.isCompleted) {
      _officialFallbackReady.complete(play);
    }
  }

  Future<ResolvedPlay> waitForFinalOrOfficial() {
    final out = Completer<ResolvedPlay>();
    future.then(
      (value) {
        if (!out.isCompleted) out.complete(value);
      },
      onError: (Object error, StackTrace stack) {
        if (!out.isCompleted) out.completeError(error, stack);
      },
    );
    _officialFallbackReady.future.then((play) {
      if (!out.isCompleted) out.complete(play);
    });
    return out.future;
  }
}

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

/// 后台缓存升级专用宽限：缓存已经在本地出声，不用 6 秒低品宽限急着收尾，
final backgroundCacheUpgradeGraceProvider = Provider<Duration>(
  (_) => const Duration(seconds: 15),
);

/// 下一首预取专用宽限：预取不阻塞当前播放，给补源和酷狗 VIP 线路更长时间
final nextTrackPrefetchGraceProvider = Provider<Duration>(
  (_) => const Duration(seconds: 15),
);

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
  Timer? _startupWatchdog;
  Timer? _bufferingWatchdog;
  Timer? _bufferingRetryTimer;
  double _bufferingBaseline = 0;
  DateTime? _bufferingArmedAt;
  int _bufferingRetryAttempt = 0;
  bool _bufferingRecoveryInFlight = false;
  int _loadToken = 0;
  double _pendingStartAt = 0;
  String _activeAttemptId = '';
  _NextTrackPrefetch? _prefetch;

  /// 当前这次加载是否还在等待真正出声（有播放进度）。
  bool _startupPending = false;
  int _startupToken = 0;
  String _startupAttemptId = '';
  double _startupBaseline = 0;
  bool _startupReadySeen = false;

  /// 原生时间事件是否明确回报过 playing=true（后台/锁屏时可能只补发一次）。
  bool _startupPlayingSeen = false;

  /// 起播阶段最近一次原生时间事件的位置，用于在事件顺序错位时补确认。
  double? _startupLastEventPosition;
  DateTime? _startupArmedAt;

  /// 本次实际交给内核的音频直链标识（host+path，不含签名参数）。
  String? _activeStreamKey;
  String? _activeStreamHost;

  /// 本会话里已经拉流失败的直链标识；重试当前曲时优先避开它，改用备用地址。
  final Set<String> _failedStreamKeys = <String>{};
  final List<String> _failedStreamKeyOrder = <String>[];

  /// 正在后台尝试升级缓存音质的曲目，避免同一首并发重复取流。
  final Set<String> _cacheUpgradeInFlight = <String>{};

  /// 本地曲目在线补歌词的本会话缓存（key 带歌名/歌手，改标签后失效；空文档表示查过但没有）。
  final Map<String, LyricDocument> _localOnlineLyrics =
      <String, LyricDocument>{};

  /// 本次会话里已经从文件重抽过封面的本地路径，避免每次播放重复解析标签。
  final Set<String> _localCoverExtractChecked = <String>{};

  /// 本轮播放里已经失败并自动跳过的曲目 id；成功开播或用户手动选曲时清空。
  final Set<String> _failedTrackIds = <String>{};

  /// 本轮已经自动重试过一次的曲目 id；避免网络抖动时直接连续跳歌。
  final Set<String> _retriedTrackIds = <String>{};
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
      _startupWatchdog?.cancel();
      _bufferingWatchdog?.cancel();
      _bufferingRetryTimer?.cancel();
      _prefetch = null;
    });

    unawaited(_restoreSession());
    return const PlayerState();
  }

  // MARK: - 对外操作

  AudioQualityPreference _globalQuality() =>
      ref.read(appSettingsProvider).qualityPreference;

  /// 当前这首歌实际应使用的音质档位：单曲指定 > 搜索音质 > 全局设置。
  AudioQualityPreference effectivePreferenceFor(
    Track track, {
    String? contextOrigin,
  }) {
    final origin = contextOrigin ?? state.queueOrigin;
    if (origin != 'search') return _globalQuality();
    final pinned = state.pinnedQuality[track.id];
    if (pinned != null) return pinned;
    return ref.read(appSettingsProvider).searchAuditionQuality ??
        _globalQuality();
  }

  /// 与 [effectivePreferenceFor] 对应的档位来源，用于播放页标签和诊断日志。
  PlaybackQualityOrigin effectiveQualityOriginFor(
    Track track, {
    String? contextOrigin,
  }) {
    final origin = contextOrigin ?? state.queueOrigin;
    if (origin != 'search') return PlaybackQualityOrigin.global;
    if (state.pinnedQuality.containsKey(track.id)) {
      return PlaybackQualityOrigin.pinned;
    }
    return ref.read(appSettingsProvider).searchAuditionQuality != null
        ? PlaybackQualityOrigin.searchAudition
        : PlaybackQualityOrigin.global;
  }

  Map<String, AudioQualityPreference> _prunePinned(
    Iterable<Track> queue, {
    Map<String, AudioQualityPreference>? source,
  }) {
    final current = source ?? state.pinnedQuality;
    if (current.isEmpty) return const <String, AudioQualityPreference>{};
    final ids = queue.map((item) => item.id).toSet();
    final kept = <String, AudioQualityPreference>{
      for (final entry in current.entries)
        if (ids.contains(entry.key)) entry.key: entry.value,
    };
    return kept.isEmpty
        ? const <String, AudioQualityPreference>{}
        : Map<String, AudioQualityPreference>.unmodifiable(kept);
  }

  Future<void> playTrack(
    Track track, {
    List<Track>? queue,
    int? index,
    String origin = 'normal',
    bool setPin = false,
    AudioQualityPreference? pinQuality,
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
    _retriedTrackIds.clear();
    // 搜索队列保留仍在列表里的单曲指定；切到非搜索队列立即清空。
    var pins = origin == 'search'
        ? _prunePinned(
            list,
            source: state.queueOrigin == 'search'
                ? state.pinnedQuality
                : const <String, AudioQualityPreference>{},
          )
        : const <String, AudioQualityPreference>{};
    if (origin == 'search' && setPin) {
      final next = Map<String, AudioQualityPreference>.of(pins);
      if (pinQuality == null) {
        next.remove(track.id);
      } else {
        next[track.id] = pinQuality;
      }
      pins = next.isEmpty
          ? const <String, AudioQualityPreference>{}
          : Map<String, AudioQualityPreference>.unmodifiable(next);
    }
    // 队列与来源必须一次写入：FM 控制器靠 queueOrigin 判断是否在播，
    // 分两次改会先看到旧来源 normal，把刚开播的私人 FM 误停。
    state = state.copyWith(
      queue: List<Track>.unmodifiable(list),
      index: at,
      queueOrigin: origin,
      pinnedQuality: pins,
    );
    await _loadAndPlay(track, startAt: 0, autoPlay: true);
  }

  Future<void> playAt(int index, {bool autoPlay = true}) async {
    if (index < 0 || index >= state.queue.length) return;
    // 手动点播/切歌重新建立一次失败记录，允许再次尝试之前失败过的曲目。
    _failedTrackIds.clear();
    _retriedTrackIds.clear();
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
      _disarmStartupWatchdog();
      _disarmBufferingWatchdog();
      _resetBufferingRetryState();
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
      state = state.copyWith(status: PlaybackStatus.playing);
      _syncClockPlaying();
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
    final fromPos = _clock.position;
    _clock.seekTo(target);
    final attemptTag = _activeAttemptId.isEmpty ? null : _activeAttemptId;
    KesongLog.instance.info(
      'playback',
      'playback.seek.start',
      message: '用户发起进度定位',
      fields: <String, Object?>{
        'from': fromPos,
        'to': target,
        'status': state.status.name,
        'resolver': state.resolverName,
        'bitrate': state.playbackBitrate,
      },
      attemptId: attemptTag,
    );
    if (state.status == PlaybackStatus.idle) {
      _pendingStartAt = target;
      unawaited(_saveSession());
      return;
    }
    // 用户拖动进度条后重新给缓冲恢复留完整时间，不沿用拖动前已经等待的秒数。
    if (state.buffering && !_startupPending) {
      _resetBufferingRetryState();
      _armBufferingWatchdogIfNeeded();
    }
    try {
      final outcome = await _engine.seek(target);
      {
        final driftSec = (outcome.position - target).abs();
        final fields = <String, Object?>{
          'target': outcome.target,
          'actual': outcome.position,
          'finished': outcome.finished,
          'elapsedMs': outcome.elapsedMs,
          'driftSec': driftSec,
        };
        if (!outcome.finished || driftSec > 1.5) {
          KesongLog.instance.warn(
            'playback',
            'playback.seek.drift',
            message: '原生进度落点偏离目标（疑似流不支持随机定位退回开头或定位被取消）',
            fields: fields,
            attemptId: attemptTag,
          );
          // 原生已退回实际播放点（如 0），把本地时钟对齐到真实位置，避免 UI 与声音脱节。
          if (outcome.position.isFinite && outcome.position >= 0) {
            _clock.seekTo(outcome.position);
          }
        } else {
          KesongLog.instance.info(
            'playback',
            'playback.seek.ok',
            message: '进度定位已落到目标位置',
            fields: fields,
            attemptId: attemptTag,
          );
        }
      }
    } on PlayerEngineException catch (error) {
      _setError(error.message);
    }
    if (_prefetch != null &&
        state.duration > 0 &&
        state.duration - _clock.position > _kNextTrackPrefetchLead.inSeconds) {
      // 往回拖得离结尾还远，旧预取结果可能放到过期且暂时用不上，重新等下次临近结尾再预取。
      _prefetch = null;
    }
    _maybePrefetchNext(position: _clock.position, duration: state.duration);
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
      final prefetched = _prefetch;
      if (prefetched != null &&
          prefetched.queueIndex >= 0 &&
          prefetched.queueIndex < state.queue.length &&
          prefetched.queueIndex != state.index &&
          state.queue[prefetched.queueIndex].id == prefetched.track.id) {
        target = prefetched.queueIndex;
      } else {
        target = _randomShuffleIndex();
      }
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
    _prefetch = null;
    state = state.copyWith(mode: nextMode);
    unawaited(_saveSession());
  }

  Future<void> retry() async {
    final track = state.track;
    if (track == null) return;
    _failedTrackIds.clear();
    _retriedTrackIds.clear();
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
      pinnedQuality: _prunePinned(next),
    );
    unawaited(_saveSession());
  }

  /// 「不喜欢」的队列联动：把队列里还没播的同款曲全部移除；
  Future<void> replaceLocalTrack(Track oldTrack, Track updated) async {
    final oldPath = '${oldTrack.data['localPath'] ?? ''}';
    bool matches(Track item) =>
        item.id == oldTrack.id ||
        (oldPath.isNotEmpty && '${item.data['localPath'] ?? ''}' == oldPath);
    var queueChanged = false;
    final queue = <Track>[
      for (final item in state.queue)
        if (matches(item)) (queueChanged = true, updated).$2 else item,
    ];
    final current = state.track;
    final currentChanged = current != null && matches(current);
    if (!queueChanged && !currentChanged) return;
    final nextQueue = queue.isEmpty && currentChanged
        ? <Track>[updated]
        : queue;
    state = state.copyWith(
      track: currentChanged ? updated : current,
      queue: List<Track>.unmodifiable(nextQueue),
      lyricOffset: _offsetOf((currentChanged ? updated : current)?.id ?? ''),
    );
    await _saveSession();
  }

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
        pinnedQuality: _prunePinned(kept),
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
          pinnedQuality: _prunePinned(kept),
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
      pinnedQuality: _prunePinned(kept),
    );
    await playAt(targetIndex);
    return true;
  }

  /// 下一首播放：已在本曲之后就不重复插；已在队列别处就挪到当前曲后面。
  bool playNext(Track track, {String originWhenEmpty = 'normal'}) {
    if (state.track == null || state.index < 0) {
      final pins = originWhenEmpty == 'search'
          ? _prunePinned(
              <Track>[track],
              source: state.queueOrigin == 'search'
                  ? state.pinnedQuality
                  : const <String, AudioQualityPreference>{},
            )
          : const <String, AudioQualityPreference>{};
      state = state.copyWith(
        queue: List<Track>.unmodifiable(<Track>[track]),
        index: 0,
        queueOrigin: originWhenEmpty,
        pinnedQuality: pins,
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
    final keepOrigin = state.queueOrigin == 'fm' ? 'normal' : state.queueOrigin;
    if (state.index < 0) {
      final removed = state.queue.length;
      state = state.copyWith(
        queue: const <Track>[],
        index: -1,
        queueOrigin: keepOrigin,
        pinnedQuality: const <String, AudioQualityPreference>{},
      );
      unawaited(_saveSession());
      return removed;
    }
    final removed = state.queue.length - (state.index + 1);
    if (removed <= 0) return 0;
    final kept = state.queue.sublist(0, state.index + 1);
    state = state.copyWith(
      queue: List<Track>.unmodifiable(kept),
      queueOrigin: keepOrigin,
      pinnedQuality: _prunePinned(kept),
    );
    unawaited(_saveSession());
    return removed;
  }

  /// 下载并保留某首歌：已有达标自动缓存直接转为已下载，不重复下载；
  Future<void> downloadTrackOffline(
    Track track, {
    AudioQualityPreference? preference,
    bool Function()? isCancelled,
  }) async {
    await _cache.ensureReady();
    if (isCancelled?.call() == true) throw const CacheDownloadCanceled();
    final pref = preference ?? ref.read(appSettingsProvider).qualityPreference;
    final existing = _cache.entryFor(track.id);
    final usable =
        existing != null && existing.file.isNotEmpty && existing.size > 0;
    if (usable) {
      if (existing.downloaded) return;
      if (existing.meetsPreference(pref)) {
        await _cache.markDownloaded(track.id);
        return;
      }
      try {
        final resolved = await _resolveTrack(track, pref);
        if (isCancelled?.call() == true) throw const CacheDownloadCanceled();
        await _cache.cachePlaybackResult(
          track: track,
          url: resolved.url,
          via: _viaForCache(resolved),
          resolverName: resolved.resolverName,
          preference: pref,
          downloaded: true,
          isCancelled: isCancelled,
        );
      } on CacheDownloadCanceled {
        rethrow;
      } catch (_) {
        final latest = _cache.entryFor(track.id);
        if (latest != null &&
            latest.file.isNotEmpty &&
            latest.size > 0 &&
            !latest.downloaded) {
          await _cache.markDownloaded(track.id);
        }
        _cache.dismissProgress(track.id);
      }
      return;
    }
    final resolved = await _resolveTrack(track, pref);
    if (isCancelled?.call() == true) throw const CacheDownloadCanceled();
    await _cache.cachePlaybackResult(
      track: track,
      url: resolved.url,
      via: _viaForCache(resolved),
      resolverName: resolved.resolverName,
      preference: pref,
      downloaded: true,
      isCancelled: isCancelled,
    );
  }

  /// 兼容旧调用：离线缓存现已升级为下载保留。
  Future<void> cacheTrackOffline(Track track) => downloadTrackOffline(track);

  /// 导出前准备：优先按用户音质偏好取流；已有达标缓存直接复用并转为下载保留；
  Future<ExportPreparation> prepareExportEntry(
    Track track, {
    AudioQualityPreference? preference,
  }) async {
    final pref = preference ?? ref.read(appSettingsProvider).qualityPreference;
    await _cache.ensureReady();
    final existing = _cache.entryFor(track.id);
    final usable =
        existing != null && existing.file.isNotEmpty && existing.size > 0;
    if (usable && existing.meetsPreference(pref)) {
      final entry = existing.downloaded
          ? existing
          : (await _cache.markDownloaded(track.id) ?? existing);
      return ExportPreparation(entry: entry);
    }
    try {
      final resolved = await _resolveTrack(track, pref);
      final entry = await _cache.cachePlaybackResult(
        track: track,
        url: resolved.url,
        via: _viaForCache(resolved),
        resolverName: resolved.resolverName,
        preference: pref,
        downloaded: true,
      );
      final latest = _cache.entryFor(track.id) ?? entry;
      final note = latest.meetsPreference(pref)
          ? null
          : '音源没有${_qualityName(pref)}音质，已按${latest.qualityLabel}导出';
      return ExportPreparation(entry: latest, note: note);
    } catch (_) {
      if (usable) {
        final entry = existing.downloaded
            ? existing
            : (await _cache.markDownloaded(track.id) ?? existing);
        _cache.dismissProgress(track.id);
        return ExportPreparation(
          entry: entry,
          note: '在线获取失败，已导出已有的${entry.qualityLabel}缓存',
        );
      }
      rethrow;
    }
  }

  static String _qualityName(AudioQualityPreference pref) => pref.shortLabel;

  bool _isBackgroundLifecycle() {
    final lifecycle = ref.read(appLifecycleProvider);
    return lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached;
  }

  /// 本地缓存已经先起播成功后，后台再尝试在线升级；升级成功只更新缓存供下次播放，
  void _startBackgroundCacheUpgrade({
    required Track track,
    required AudioQualityPreference preference,
    PlaybackQualityOrigin qualityOrigin = PlaybackQualityOrigin.global,
  }) {
    if (!_cacheUpgradeInFlight.add(track.id)) return;
    final attemptId = newKesongAttemptId('up');
    KesongLog.instance.info(
      'playback',
      'playback.cache.upgrade.background',
      message: '已离线缓存起播，后台尝试升级音质',
      fields: <String, Object?>{
        'preference': preference.name,
        'qualityOrigin': qualityOrigin.name,
      },
      attemptId: attemptId,
    );
    final upgradeGrace = ref.read(backgroundCacheUpgradeGraceProvider);
    unawaited(() async {
      try {
        final resolved = await _resolveTrack(
          track,
          preference,
          attemptId: attemptId,
          fallbackGraceOverride: upgradeGrace,
        );
        if (!ref.mounted) return;
        final existing = _cache.entryFor(track.id);
        if (existing == null || existing.file.isEmpty) return;
        final existingBitrate = _cachedBitrateOf(existing);
        final existingRank = qualityRankForBitrate(
          existingBitrate,
          format: existing.file.toLowerCase().endsWith('.flac') ? 'flac' : null,
        );
        final resolvedRank = qualityRankForBitrate(
          resolved.url.bitrate,
          format: resolved.url.format,
        );
        if (existingRank > 0 &&
            resolvedRank > 0 &&
            resolvedRank <= existingRank) {
          await _cache.markUpgradeSkipped(track.id, preference);
          KesongLog.instance.info(
            'playback',
            'playback.cache.upgrade.skipped',
            message: '在线升级未拿到更高音质，继续使用现有缓存',
            fields: <String, Object?>{
              'existingRank': existingRank,
              'resolvedRank': resolvedRank,
              'bitrate': resolved.url.bitrate,
              'resolver': resolved.resolverName,
            },
            attemptId: attemptId,
          );
          return;
        }
        final entry = await _cache.cachePlaybackResult(
          track: track,
          url: resolved.url,
          via: _viaForCache(resolved),
          resolverName: resolved.resolverName,
          preference: preference,
        );
        KesongLog.instance.info(
          'playback',
          'playback.cache.upgrade.ok',
          message: '后台升级缓存完成',
          fields: <String, Object?>{
            'bitrate': entry.bitrate,
            'quality': entry.qualityLabel,
            'resolver': resolved.resolverName,
          },
          attemptId: attemptId,
        );
      } catch (error) {
        if (!ref.mounted) return;
        // 网络抖动/超时不算「无改善」：不写跳过标记，下次播放继续尝试升级。
        KesongLog.instance.warn(
          'playback',
          'playback.cache.upgrade.failed',
          message: '后台缓存升级失败，保留现有缓存，下次播放再试',
          fields: <String, Object?>{'error': '$error'},
          attemptId: attemptId,
        );
      } finally {
        _cacheUpgradeInFlight.remove(track.id);
      }
    }());
  }

  bool _cacheLikelyPlaysDirect(Track track, AudioQualityPreference preference) {
    final cached = _cache.entryFor(track.id);
    if (cached == null || cached.file.isEmpty) return false;
    if (cached.downloaded || preference == AudioQualityPreference.standard) {
      return true;
    }
    final cachedBitrate = _cachedBitrateOf(cached);
    final cachedRank = qualityRankForBitrate(
      cachedBitrate,
      format: cached.file.toLowerCase().endsWith('.flac') ? 'flac' : null,
    );
    return cachedRank >= preference.expectedRank ||
        cached.isUpgradeSkippedRecently(preference);
  }

  void _maybePrefetchNext({
    required double position,
    required double duration,
  }) {
    if (_prefetch != null) return;
    if (state.status != PlaybackStatus.playing) return;
    final current = state.track;
    if (current == null || state.queue.length <= 1) return;
    // 本地文件不需要在线预取。
    if (current.source.id == MusicSource.local.id) return;
    if (state.mode == PlayMode.repeatOne) return;
    final total = duration > 0 ? duration : state.duration;
    if (total <= 0) return;
    final remaining = total - position;
    if (remaining < 0 || remaining > _kNextTrackPrefetchLead.inSeconds) return;

    int? targetIndex;
    switch (state.mode) {
      case PlayMode.order:
        if (state.index + 1 < state.queue.length) targetIndex = state.index + 1;
      case PlayMode.repeatAll:
        targetIndex = (state.index + 1) % state.queue.length;
      case PlayMode.shuffle:
        targetIndex = _randomShuffleIndex();
      case PlayMode.repeatOne:
        return;
    }
    if (targetIndex == null ||
        targetIndex == state.index ||
        targetIndex < 0 ||
        targetIndex >= state.queue.length) {
      return;
    }
    final target = state.queue[targetIndex];
    if (target.source.id == MusicSource.local.id) return;
    final preference = effectivePreferenceFor(target);
    final qualityOrigin = effectiveQualityOriginFor(target);
    if (_cacheLikelyPlaysDirect(target, preference)) return;

    final attemptId = newKesongAttemptId('pf');
    final job = _NextTrackPrefetch(
      track: target,
      queueIndex: targetIndex,
      preference: preference,
      attemptId: attemptId,
    );
    _prefetch = job;
    KesongLog.instance.info(
      'playback',
      'playback.prefetch.start',
      message: '提前预取下一首：${target.title}',
      fields: <String, Object?>{
        'title': target.title,
        'ref': target.ref,
        'source': target.source.id,
        'currentIndex': state.index,
        'nextIndex': targetIndex,
        'queueLength': state.queue.length,
        'mode': state.mode.name,
        'preference': preference.name,
        'qualityOrigin': qualityOrigin.name,
        'remainingMs': (remaining * 1000).round(),
      },
      attemptId: attemptId,
    );
    job.start(
      _resolveTrack(
        target,
        preference,
        attemptId: attemptId,
        fallbackGraceOverride: ref.read(nextTrackPrefetchGraceProvider),
        onOfficialFallback: job.noteOfficialFallback,
      ),
    );
  }

  _NextTrackPrefetch? _takeMatchingPrefetch(
    Track track,
    AudioQualityPreference preference,
  ) {
    final job = _prefetch;
    if (job == null) return null;
    _prefetch = null;
    if (job.track.id != track.id || job.preference != preference) {
      KesongLog.instance.info(
        'playback',
        'playback.prefetch.discard',
        message: '预取曲目或音质偏好已变化，切歌时改为重新取流',
        fields: <String, Object?>{
          'prefetchedTitle': job.track.title,
          'playingTitle': track.title,
          'prefetchedPreference': job.preference.name,
          'preference': preference.name,
        },
        attemptId: job.attemptId,
      );
      return null;
    }
    if (job.failure != null) {
      KesongLog.instance.info(
        'playback',
        'playback.prefetch.failed',
        message: '下一首预取失败，切歌时改为重新取流',
        fields: <String, Object?>{
          'title': job.track.title,
          'ref': job.track.ref,
          'error': '${job.failure}',
        },
        attemptId: job.attemptId,
      );
      return null;
    }
    return job;
  }

  Future<ResolvedPlay> _resolveFromPrefetch(
    _NextTrackPrefetch prefetch, {
    required String attemptId,
  }) async {
    final log = KesongLog.instance;
    final cachedResult = prefetch.resolved;
    if (cachedResult != null) {
      log.info(
        'playback',
        'playback.prefetch.hit',
        message: '切歌命中已完成的下一首预取结果',
        fields: <String, Object?>{
          'title': prefetch.track.title,
          'ref': prefetch.track.ref,
          'bitrate': cachedResult.url.bitrate,
          'format': cachedResult.url.format,
          'resolver': cachedResult.resolverName ?? 'official',
          'preference': prefetch.preference.name,
          'prefetchAttemptId': prefetch.attemptId,
        },
        attemptId: attemptId,
      );
      return cachedResult;
    }
    if (prefetch.failure != null) {
      Error.throwWithStackTrace(
        prefetch.failure!,
        prefetch.failureStack ?? StackTrace.current,
      );
    }
    if (_isBackgroundLifecycle()) {
      final fallback = prefetch.officialFallback;
      if (fallback != null) {
        log.warn(
          'playback',
          'playback.prefetch.background_fallback',
          message: '后台切歌时预取未完成，先用官方可播流兜底',
          fields: <String, Object?>{
            'title': prefetch.track.title,
            'ref': prefetch.track.ref,
            'bitrate': fallback.url.bitrate,
            'format': fallback.url.format,
            'preference': prefetch.preference.name,
            'prefetchAttemptId': prefetch.attemptId,
          },
          attemptId: attemptId,
        );
        return fallback;
      }
      log.warn(
        'playback',
        'playback.prefetch.background_wait',
        message: '后台切歌时预取尚未完成且暂无官方完整流，等待最终结果',
        fields: <String, Object?>{
          'title': prefetch.track.title,
          'ref': prefetch.track.ref,
          'preference': prefetch.preference.name,
          'prefetchAttemptId': prefetch.attemptId,
        },
        attemptId: attemptId,
      );
      final result = await prefetch.waitForFinalOrOfficial();
      if (prefetch.resolved == null && prefetch.officialFallback != null) {
        log.warn(
          'playback',
          'playback.prefetch.background_fallback',
          message: '后台切歌等待期间拿到官方可播流，先行兜底开播',
          fields: <String, Object?>{
            'title': prefetch.track.title,
            'ref': prefetch.track.ref,
            'bitrate': result.url.bitrate,
            'format': result.url.format,
            'preference': prefetch.preference.name,
            'prefetchAttemptId': prefetch.attemptId,
          },
          attemptId: attemptId,
        );
      }
      return result;
    }
    log.info(
      'playback',
      'playback.prefetch.wait',
      message: '切歌时预取尚未完成，继续等待本轮剩余竞速时间',
      fields: <String, Object?>{
        'title': prefetch.track.title,
        'ref': prefetch.track.ref,
        'preference': prefetch.preference.name,
        'prefetchAttemptId': prefetch.attemptId,
      },
      attemptId: attemptId,
    );
    return prefetch.future;
  }

  Future<ResolvedPlay> _resolveWithBackgroundFallback(
    Track track,
    AudioQualityPreference preference, {
    required String attemptId,
    Set<String> skipResolverNames = const <String>{},
  }) {
    final log = KesongLog.instance;
    final out = Completer<ResolvedPlay>();
    var fromOfficialFallback = false;
    final resolved = _resolveTrack(
      track,
      preference,
      skipResolverNames: skipResolverNames,
      attemptId: attemptId,
      onOfficialFallback: (play) {
        if (out.isCompleted) return;
        fromOfficialFallback = true;
        out.complete(play);
      },
    );
    resolved.then(
      (play) {
        if (!out.isCompleted) out.complete(play);
      },
      onError: (Object error, StackTrace stack) {
        if (!out.isCompleted) out.completeError(error, stack);
      },
    );
    return out.future.then((play) {
      if (fromOfficialFallback) {
        log.warn(
          'playback',
          'playback.background_fallback',
          message: '后台切歌且没有预取结果，先用官方可播流兜底',
          fields: <String, Object?>{
            'title': track.title,
            'ref': track.ref,
            'bitrate': play.url.bitrate,
            'format': play.url.format,
            'preference': preference.name,
          },
          attemptId: attemptId,
        );
      }
      return play;
    });
  }

  /// 按来源会员预判选择取流策略：会员官方优先；非会员当前账号的 VIP 曲目
  Future<ResolvedPlay> _resolveTrack(
    Track track,
    AudioQualityPreference preference, {
    Set<String> skipResolverNames = const <String>{},
    String? attemptId,
    Duration? fallbackGraceOverride,
    void Function(ResolvedPlay play)? onOfficialFallback,
  }) {
    final memberships = ref.read(sourceMembershipSnapshotProvider);
    final refreshMembership = ref.read(membershipRefreshProvider);
    final officialLastFor = ref.read(nonVipOfficialLastForTrackProvider);
    return ref
        .read(musicCatalogProvider)
        .resolve(
          track,
          preference: preference,
          skipResolverNames: skipResolverNames,
          preferOfficialFor: (MusicSource source) =>
              memberships.forSource(source.id).isActive,
          officialLastFor: officialLastFor,
          onPreferredOfficialFailed: (MusicSource source) {
            unawaited(refreshMembership(source.id).catchError((Object _) {}));
          },
          attemptId: attemptId,
          fallbackGraceOverride: fallbackGraceOverride,
          onOfficialFallback: onOfficialFallback,
          // 跨源酷狗 VIP 官方线路来自酷狗官方插件会员权益：仅酷狗会员有效才启用跨源首发
          // （无损走无损优先窗口，高品/标准同样让酷狗官方线路参与竞速）；未登录/非会员
          // 不白搜酷狗，也不白等窗口。
          enableCrossSourceLossless: memberships.forSource('kugou').isActive,
        );
  }

  // MARK: - 内部加载

  Future<void> _loadAndPlay(
    Track track, {
    required double startAt,
    required bool autoPlay,
    String? retryOf,
    Set<String> skipResolverNames = const <String>{},
    bool bufferingRecovery = false,
  }) async {
    final token = ++_loadToken;
    _disarmStartupWatchdog();
    _disarmBufferingWatchdog();
    if (!bufferingRecovery) _resetBufferingRetryState();
    _activeStreamKey = null;
    _activeStreamHost = null;
    // 切歌/重新加载时取消上一首还在跑的跨平台补源请求，避免旧线路占住插件运行时。
    ref.read(musicCatalogProvider).cancelPendingCrossPlatform();
    final attemptId = newKesongAttemptId();
    _activeAttemptId = attemptId;
    final log = KesongLog.instance;
    final qualityOrigin = effectiveQualityOriginFor(track);
    final requestedPreference = effectivePreferenceFor(track);
    log.info(
      'playback',
      'play.start',
      message: '${track.title} · ${track.artist}',
      fields: <String, Object?>{
        'source': track.source.id,
        'ref': track.ref,
        'title': track.title,
        'artist': track.artist,
        'preference': requestedPreference.name,
        'qualityOrigin': qualityOrigin.name,
        'autoPlay': autoPlay,
        'startAt': startAt,
        'queueIndex': state.index,
        'queueLength': state.queue.length,
        'mode': state.mode.name,
        if (retryOf != null && retryOf.isNotEmpty) 'retryOf': retryOf,
      },
      attemptId: attemptId,
    );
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
      playbackPreference: requestedPreference,
      qualityOrigin: qualityOrigin,
    );
    unawaited(_saveSession());

    if (track.source.id == MusicSource.local.id) {
      await _loadAndPlayLocal(
        track,
        token: token,
        startAt: startAt,
        autoPlay: autoPlay,
        attemptId: attemptId,
      );
      if (token == _loadToken && state.track?.id == track.id) {
        await _loadLyric(track, token);
      }
      return;
    }

    await _cache.ensureReady();
    if (token != _loadToken) return;
    final preference = requestedPreference;
    final prefetched = _takeMatchingPrefetch(track, preference);
    final usedPrefetch = prefetched != null;
    final cached = _cache.entryFor(track.id);
    if (cached != null && cached.file.isNotEmpty) {
      final cachedBitrate = _cachedBitrateOf(cached);
      final cachedRank = qualityRankForBitrate(
        cachedBitrate,
        format: cached.file.toLowerCase().endsWith('.flac') ? 'flac' : null,
      );
      // 无论自动缓存还是主动下载，都先本地直接播放；只要缓存低于当前偏好且
      // 近期没有「升级无改善」标记，就在本地起播成功后再后台试升级，
      // 拿到更高档位替换缓存（已下载标记会保留）。
      final shouldUpgrade =
          preference != AudioQualityPreference.standard &&
          cachedRank < preference.expectedRank &&
          !cached.isUpgradeSkippedRecently(preference);
      log.info(
        'playback',
        shouldUpgrade ? 'playback.cache.upgrade' : 'playback.cache.try',
        message: shouldUpgrade ? '缓存音质低于偏好，先离线起播并后台升级' : '命中离线缓存，直接播放',
        fields: <String, Object?>{
          'cachedBitrate': cachedBitrate,
          'cachedQuality': cached.qualityLabel,
          'preference': preference.name,
          'qualityOrigin': qualityOrigin.name,
          'downloaded': cached.downloaded,
        },
        attemptId: attemptId,
      );
      final playedLocal = await _tryPlayCached(
        track: track,
        entry: cached,
        token: token,
        startAt: startAt,
        autoPlay: autoPlay,
        preference: preference,
        qualityOrigin: qualityOrigin,
        attemptId: attemptId,
      );
      if (playedLocal) {
        log.info(
          'playback',
          'playback.ready',
          message: '${track.title} · 离线缓存播放',
          fields: <String, Object?>{
            'via': cached.viaSource,
            'resolver': '离线缓存',
            'bitrate': cachedBitrate,
            'quality': cached.qualityLabel,
            'preference': preference.name,
            'qualityOrigin': qualityOrigin.name,
            'backgroundUpgrade': shouldUpgrade,
          },
          attemptId: attemptId,
        );
        if (shouldUpgrade && token == _loadToken) {
          _startBackgroundCacheUpgrade(
            track: track,
            preference: preference,
            qualityOrigin: qualityOrigin,
          );
        }
        return;
      }
      if (token != _loadToken) return;
    }

    // 取流与歌词并行，谁先回来谁先用，互不阻塞。
    final lyricFuture = _loadLyric(track, token);

    ResolvedPlay resolved;
    try {
      if (prefetched != null) {
        resolved = await _resolveFromPrefetch(prefetched, attemptId: attemptId);
      } else if (_isBackgroundLifecycle()) {
        resolved = await _resolveWithBackgroundFallback(
          track,
          preference,
          attemptId: attemptId,
          skipResolverNames: skipResolverNames,
        );
      } else {
        resolved = await _resolveTrack(
          track,
          preference,
          attemptId: attemptId,
          skipResolverNames: skipResolverNames,
        );
      }
    } on SourceException catch (error) {
      if (token != _loadToken) return;
      log.error(
        'playback',
        'playback.resolve.error',
        message: error.message,
        fields: <String, Object?>{
          'errorType': 'source',
          'preference': preference.name,
          'hasCache': cached != null && cached.file.isNotEmpty,
          'trace': error.trace,
        },
        attemptId: attemptId,
      );
      if (cached != null &&
          cached.file.isNotEmpty &&
          await _tryPlayCached(
            track: track,
            entry: cached,
            token: token,
            startAt: startAt,
            autoPlay: autoPlay,
            preference: preference,
            qualityOrigin: qualityOrigin,
            attemptId: attemptId,
          )) {
        log.warn(
          'playback',
          'playback.cache.fallback',
          message: '在线取流失败，回退到已有缓存',
          fields: <String, Object?>{'failed': error.message},
          attemptId: attemptId,
        );
        return;
      }
      if (token != _loadToken) return;
      state = state.copyWith(
        resolveNote: error.trace.isNotEmpty
            ? error.trace.join('\n')
            : error.message,
      );
      await _handlePlaybackFailure(
        error.message,
        token: token,
        trace: error.trace,
      );
      await lyricFuture;
      return;
    } on KesongHttpException catch (error) {
      if (token != _loadToken) return;
      log.error(
        'playback',
        'playback.resolve.error',
        message: error.message,
        fields: <String, Object?>{
          'errorType': 'http',
          'statusCode': error.statusCode,
          'preference': preference.name,
        },
        attemptId: attemptId,
      );
      if (cached != null &&
          cached.file.isNotEmpty &&
          await _tryPlayCached(
            track: track,
            entry: cached,
            token: token,
            startAt: startAt,
            autoPlay: autoPlay,
            preference: preference,
            qualityOrigin: qualityOrigin,
            attemptId: attemptId,
          )) {
        log.warn(
          'playback',
          'playback.cache.fallback',
          message: '在线取流失败，回退到已有缓存',
          fields: <String, Object?>{'failed': error.message},
          attemptId: attemptId,
        );
        return;
      }
      if (token != _loadToken) return;
      await _handlePlaybackFailure(error.message, token: token);
      await lyricFuture;
      return;
    } catch (error) {
      if (token != _loadToken) return;
      log.error(
        'playback',
        'playback.resolve.error',
        message: '取流失败：$error',
        fields: <String, Object?>{
          'errorType': 'unexpected',
          'preference': preference.name,
        },
        attemptId: attemptId,
      );
      if (cached != null &&
          cached.file.isNotEmpty &&
          await _tryPlayCached(
            track: track,
            entry: cached,
            token: token,
            startAt: startAt,
            autoPlay: autoPlay,
            preference: preference,
            qualityOrigin: qualityOrigin,
            attemptId: attemptId,
          )) {
        log.warn(
          'playback',
          'playback.cache.fallback',
          message: '在线取流失败，回退到已有缓存',
          fields: <String, Object?>{'failed': '$error'},
          attemptId: attemptId,
        );
        return;
      }
      if (token != _loadToken) return;
      await _handlePlaybackFailure('取流失败：$error', token: token);
      await lyricFuture;
      return;
    }
    if (token != _loadToken) return;
    resolved = _preferBackupIfFailed(resolved);
    final playUrl = resolved.url;
    final latestCached = _cache.entryFor(track.id);
    if (latestCached != null && latestCached.file.isNotEmpty) {
      final latestBitrate = _cachedBitrateOf(latestCached);
      final latestRank = qualityRankForBitrate(
        latestBitrate,
        format: latestCached.file.toLowerCase().endsWith('.flac')
            ? 'flac'
            : null,
      );
      final resolvedRank = qualityRankForBitrate(
        playUrl.bitrate,
        format: playUrl.format,
      );
      if (latestRank > 0 && resolvedRank > 0 && resolvedRank <= latestRank) {
        await _cache.markUpgradeSkipped(track.id, preference);
        if (await _tryPlayCached(
          track: track,
          entry: latestCached,
          token: token,
          startAt: startAt,
          autoPlay: autoPlay,
          preference: preference,
          qualityOrigin: qualityOrigin,
          attemptId: attemptId,
        )) {
          log.info(
            'playback',
            'playback.cache.same_quality',
            message: '在线结果不高于本地缓存，直接复用缓存文件',
            fields: <String, Object?>{
              'cachedBitrate': latestBitrate,
              'onlineBitrate': playUrl.bitrate,
              'resolver': resolved.resolverName,
            },
            attemptId: attemptId,
          );
          return;
        }
      }
    }
    final activeSource = resolved.effectiveLineSource;
    final resolverName = resolved.resolverName;
    log.info(
      'playback',
      'playback.resolve.ok',
      message:
          '${track.title} · ${activeSource.label}${resolverName == null ? '官方' : ' · $resolverName'}',
      fields: <String, Object?>{
        'via': activeSource.id,
        'viaRef': resolved.via.ref,
        'originSource': track.source.id,
        'lineSource': activeSource.id,
        if (resolved.lineLabel != null) 'lineLabel': resolved.lineLabel,
        'resolver': resolverName ?? 'official',
        'bitrate': playUrl.bitrate,
        'format': playUrl.format,
        'partial': playUrl.partial,
        'actualQuality': resolved.actualQuality,
        'preference': preference.name,
        'qualityOrigin': qualityOrigin.name,
        'prefetched': usedPrefetch,
      },
      attemptId: attemptId,
    );

    _activeStreamKey = _streamIdentity(playUrl.url);
    _activeStreamHost = Uri.tryParse(playUrl.url)?.host;
    try {
      log.info(
        'playback',
        'playback.engine.load',
        message: '交给播放内核加载',
        fields: <String, Object?>{
          'bitrate': playUrl.bitrate,
          'format': playUrl.format,
          'hasHeaders': playUrl.headers.isNotEmpty,
        },
        attemptId: attemptId,
      );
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
          startAt: startAt,
        ),
      );
      if (token != _loadToken) return;
      if (startAt > 0) {
        await _engine.seek(startAt);
        _clock.seekTo(startAt);
      }
      log.info(
        'playback',
        'playback.engine.loaded',
        message: '播放内核已接收加载请求（等待真正就绪）',
        fields: <String, Object?>{
          'autoPlay': autoPlay,
          'bitrate': playUrl.bitrate,
          'resolver': resolverName ?? 'official',
          'host': _activeStreamHost,
          'backupCount': playUrl.backupUrls.length,
        },
        attemptId: attemptId,
      );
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
          qualityOrigin: qualityOrigin,
        );
        _startSaveTimer();
        _armStartupWatchdog(token: token, baseline: startAt);
        await _engine.play();
        if (token == _loadToken) {
          _maybePrefetchNext(
            position: _clock.position,
            duration: state.duration,
          );
        }
      } else {
        state = state.copyWith(
          status: PlaybackStatus.paused,
          resolveNote: resolved.trace.join(' · '),
          playbackSource: activeSource,
          resolverName: resolverName,
          playbackBitrate: playUrl.bitrate,
          playbackPreference: preference,
          qualityOrigin: qualityOrigin,
        );
      }
      // 保留 _retriedTrackIds：同一首自动重试恢复后再次失败就直接跳过，
      // 避免引擎反复报错时无限原地重试；手动选曲时会重新清空。
      if (token == _loadToken) {
        _failedTrackIds.clear();
        _resetBufferingRetryState();
      }
      _library.touchRecent(track);
      // 边听边自动缓存，失败不在播放页打扰；换源/更高音质会在后台重下再替换。
      unawaited(
        _cache.cachePlayback(
          track: track,
          url: resolved.url,
          via: _viaForCache(resolved),
          resolverName: resolverName,
          preference: preference,
        ),
      );
    } on PlayerEngineException catch (error) {
      if (token != _loadToken) return;
      _disarmStartupWatchdog();
      _rememberActiveStreamFailure();
      log.error(
        'playback',
        'playback.engine.error',
        message: error.message,
        fields: <String, Object?>{
          'errorType': 'engine',
          'bitrate': playUrl.bitrate,
          'resolver': resolverName ?? 'official',
        },
        attemptId: attemptId,
      );
      await _handlePlaybackFailure(
        error.message,
        token: token,
        failedResolverName: resolverName,
      );
    } catch (error) {
      if (token != _loadToken) return;
      _disarmStartupWatchdog();
      _rememberActiveStreamFailure();
      log.error(
        'playback',
        'playback.engine.error',
        message: '播放失败：$error',
        fields: <String, Object?>{
          'errorType': 'unexpected',
          'bitrate': playUrl.bitrate,
          'resolver': resolverName ?? 'official',
        },
        attemptId: attemptId,
      );
      await _handlePlaybackFailure(
        '播放失败：$error',
        token: token,
        failedResolverName: resolverName,
      );
    }
    await lyricFuture;
    // 原生 load 会清空旧歌的歌词时间轴（iOS 在 loadTrack 里重置 lyricRows，
    // 安卓 MediaMetadata 也按新歌重建）。歌词比取流先回来时，之前那次同步会被
    // 这次 load 清掉，蓝牙/手表就再也看不到歌词；所以 load 完成后必须再同步一次。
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

  /// 缓存元数据记录实际线路平台：跨平台/插件自搜时 via 的原曲来源与真实线路不同，
  Track _viaForCache(ResolvedPlay resolved) {
    final via = resolved.via;
    final lineSource = resolved.effectiveLineSource;
    if (lineSource == via.source) return via;
    return Track(
      id: '${lineSource.id}:${via.ref}',
      source: lineSource,
      title: via.title,
      artist: via.artist,
      ref: via.ref,
      album: via.album,
      cover: via.cover,
      duration: via.duration,
      quality: via.quality,
      vip: via.vip,
    );
  }

  String _localFilePathOf(Track track) {
    final raw = track.data['localPath'];
    if (raw is String && raw.trim().isNotEmpty) return raw.trim();
    return track.ref.trim();
  }

  /// 本地音频直接交给现有原生引擎播放：不取流、不补源、不探测会员、不走缓存与后台升级。
  Future<void> _loadAndPlayLocal(
    Track track, {
    required int token,
    required double startAt,
    required bool autoPlay,
    required String attemptId,
  }) async {
    final log = KesongLog.instance;
    final path = _localFilePathOf(track);
    final isLibraryItem = path.startsWith('ipod-library://');
    var exists = false;
    if (isLibraryItem) {
      exists = path.isNotEmpty;
    } else if (path.isNotEmpty) {
      try {
        exists = await File(path).exists();
      } catch (_) {
        exists = false;
      }
    }
    if (token != _loadToken) return;
    if (!exists) {
      log.warn(
        'playback',
        'playback.local.missing',
        message: '本地文件已移动或已删除',
        fields: <String, Object?>{'path': path, 'title': track.title},
        attemptId: attemptId,
      );
      _setError('本地文件已移动或已删除');
      state = state.copyWith(
        resolveNote: '本地文件已移动或已删除',
        playbackSource: MusicSource.local,
        lyricStatus: LyricLoadStatus.empty,
        lyric: const LyricDocument.empty(),
        lyricError: null,
      );
      return;
    }
    try {
      final localCoverRaw = track.data['localCoverPath'];
      final localCover = localCoverRaw is String ? localCoverRaw.trim() : '';
      await _engine.load(
        LoadRequest(
          url: isLibraryItem ? path : Uri.file(path).toString(),
          title: track.title,
          artist: track.artist,
          album: track.album ?? '',
          cover: localCover.isNotEmpty ? localCover : (track.cover ?? ''),
          duration: state.duration,
          rate: state.speed,
          startAt: startAt,
        ),
      );
      if (token != _loadToken) return;
      if (token != _loadToken) return;
      if (startAt > 0) {
        await _engine.seek(startAt);
        _clock.seekTo(startAt);
      }
      if (autoPlay) {
        _clock.setPlaying(true);
        state = state.copyWith(
          status: PlaybackStatus.playing,
          buffering: false,
          errorMessage: null,
          resolveNote: '本地音乐',
          playbackSource: MusicSource.local,
          resolverName: null,
          playbackBitrate: null,
          playbackPreference: null,

          lyricError: null,
        );
        _startSaveTimer();
        await _engine.play();
      } else {
        state = state.copyWith(
          status: PlaybackStatus.paused,
          buffering: false,
          errorMessage: null,
          resolveNote: '本地音乐',
          playbackSource: MusicSource.local,
          resolverName: null,
          playbackBitrate: null,
          playbackPreference: null,

          lyricError: null,
        );
      }
      if (token != _loadToken) return;
      _failedTrackIds.clear();
      _retriedTrackIds.remove(track.id);
      _library.touchRecent(track);
      final coverFileExists =
          localCover.isNotEmpty && File(localCover).existsSync();
      log.info(
        'playback',
        'playback.local.ready',
        message: '${track.title} · 本地文件播放',
        fields: <String, Object?>{
          'path': path,
          'format': track.data['localExt'],
          'duration': state.duration,
          'coverPath': localCover,
          'hasCover': coverFileExists,
        },
        attemptId: attemptId,
      );
      if (!coverFileExists) {
        unawaited(_ensureLocalCover(track, token: token, attemptId: attemptId));
      }
    } on PlayerEngineException catch (error) {
      if (token != _loadToken) return;
      log.warn(
        'playback',
        'playback.local.failed',
        message: error.message,
        fields: <String, Object?>{'path': path, 'title': track.title},
        attemptId: attemptId,
      );
      _setError('本地文件无法播放：${error.message}');
      state = state.copyWith(resolveNote: '本地文件无法播放');
    } catch (error) {
      if (token != _loadToken) return;
      log.warn(
        'playback',
        'playback.local.failed',
        message: '$error',
        fields: <String, Object?>{'path': path, 'title': track.title},
        attemptId: attemptId,
      );
      _setError('本地文件无法播放：$error');
      state = state.copyWith(resolveNote: '本地文件无法播放');
    }
  }

  Future<bool> _tryPlayCached({
    required Track track,
    required CacheEntry entry,
    required int token,
    required double startAt,
    required bool autoPlay,
    required AudioQualityPreference preference,
    required PlaybackQualityOrigin qualityOrigin,
    String? attemptId,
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
          startAt: startAt,
        ),
      );
      if (token != _loadToken) return true;
      if (startAt > 0) {
        await _engine.seek(startAt);
        _clock.seekTo(startAt);
      }
      final source = MusicSource.fromId(entry.viaSource);
      final cachedBitrate = _cachedBitrateOf(entry);
      if (autoPlay) {
        _clock.setPlaying(true);
        state = state.copyWith(
          status: PlaybackStatus.playing,
          errorMessage: null,
          resolveNote: '离线缓存 · ${entry.qualityLabel}',
          playbackSource: source,
          resolverName: '离线缓存',
          playbackBitrate: cachedBitrate,
          playbackPreference: preference,
          qualityOrigin: qualityOrigin,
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
          playbackPreference: preference,
          qualityOrigin: qualityOrigin,
        );
      }
      // 保留 _retriedTrackIds：同一首自动重试恢复后再次失败就直接跳过，
      // 避免引擎反复报错时无限原地重试；手动选曲时会重新清空。
      if (token == _loadToken) {
        _failedTrackIds.clear();
        _resetBufferingRetryState();
      }
      _cache.touch(entry.id);
      _library.touchRecent(track);
      final rawLrc = entry.lrc?.trim() ?? '';
      if (rawLrc.isNotEmpty) {
        final doc = parseLyricResilient(rawLrc, format: entry.lyricFormat);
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
    } catch (error) {
      // 缓存文件可能被系统清理或损坏：删掉坏条目，回落在线取流。
      KesongLog.instance.warn(
        'playback',
        'playback.cache.invalid',
        message: '缓存文件不可用，已移除坏条目并回落在线取流',
        fields: <String, Object?>{'error': '$error'},
        attemptId: attemptId,
      );
      await _cache.remove(entry.id);
      return false;
    }
  }

  Future<void> _loadLyric(Track track, int token, {Track? via}) async {
    if (state.track?.id != track.id) return;
    if (track.source.id == MusicSource.local.id) {
      final path = _localFilePathOf(track);
      final isLibraryItem = path.startsWith('ipod-library://');
      var lyricDoc = const LyricDocument.empty();
      if (isLibraryItem) {
        // 系统音乐资料库：只读 MPMediaItem.lyrics（仅本地同步过歌词的条目有值）。
        try {
          final rawLyric = await ref
              .read(localLibraryLyricReaderProvider)(path)
              .timeout(const Duration(seconds: 3));
          if (rawLyric != null && rawLyric.trim().isNotEmpty) {
            final parsed = parseLyricResilient(rawLyric);
            if (parsed.lines.isNotEmpty) lyricDoc = parsed;
          }
        } catch (_) {
          lyricDoc = const LyricDocument.empty();
        }
      } else if (path.isNotEmpty) {
        try {
          final rawLyric = await ref
              .read(localLyricReaderProvider)(path)
              .timeout(const Duration(seconds: 3));
          if (rawLyric != null && rawLyric.trim().isNotEmpty) {
            final parsed = parseLyricResilient(rawLyric);
            if (parsed.lines.isNotEmpty) lyricDoc = parsed;
          }
        } catch (_) {
          lyricDoc = const LyricDocument.empty();
        }
      }
      if (token != _loadToken || state.track?.id != track.id) return;
      if (lyricDoc.isEmpty &&
          ref.read(appSettingsProvider).localOnlineLyricFallback) {
        lyricDoc = await _loadLocalOnlineLyric(track);
        if (token != _loadToken || state.track?.id != track.id) return;
      }
      state = state.copyWith(
        lyricStatus: lyricDoc.isEmpty
            ? LyricLoadStatus.empty
            : LyricLoadStatus.ready,
        lyric: lyricDoc,
        lyricError: null,
      );
      await _syncLyricToNative();
      return;
    }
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
      _cache.cacheLyric(track.id, fetch.raw, format: fetch.format);
      final doc = parseLyricResilient(fetch.raw, format: fetch.format);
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

  /// 本地起播时没有可用封面文件：先（每个路径一次）重抽内嵌/同目录封面，
  Future<void> _ensureLocalCover(
    Track track, {
    required int token,
    required String attemptId,
  }) async {
    final path = _localFilePathOf(track);
    final resolver = ref.read(localCoverResolverProvider);
    String cover = '';
    final isLibraryItem = path.startsWith('ipod-library://');
    if (!isLibraryItem && path.isNotEmpty) {
      final checkedKey = '${track.id}|${track.title}|${track.artist}';
      if (_localCoverExtractChecked.add(checkedKey)) {
        try {
          final extracted = await resolver
              .extractLocalCovers(<String>[path])
              .timeout(const Duration(seconds: 5));
          cover = extracted[path] ?? '';
        } catch (_) {
          cover = '';
        }
      }
    }
    if (!ref.mounted || token != _loadToken || state.track?.id != track.id) {
      return;
    }
    if (cover.isEmpty &&
        ref.read(appSettingsProvider).localOnlineCoverFallback) {
      try {
        cover = await resolver
            .fetchOnlineCover(
              title: track.title,
              artist: track.artist,
              duration: track.duration != null && track.duration! > 0
                  ? Duration(milliseconds: (track.duration! * 1000).round())
                  : null,
            )
            .timeout(const Duration(seconds: 12));
      } catch (_) {
        cover = '';
      }
    }
    if (cover.isEmpty || !File(cover).existsSync()) return;
    if (!ref.mounted || token != _loadToken || state.track?.id != track.id) {
      return;
    }
    Track withCover(Track source) {
      final data = Map<String, dynamic>.of(source.data);
      data['localCoverPath'] = cover;
      return source.copyWith(data: data);
    }

    state = state.copyWith(
      track: withCover(track),
      queue: List<Track>.unmodifiable(<Track>[
        for (final item in state.queue)
          if (item.id == track.id) withCover(item) else item,
      ]),
    );
    KesongLog.instance.info(
      'playback',
      'playback.local.cover_ready',
      message: '${track.title} · 本地曲目封面已补齐',
      fields: <String, Object?>{'coverPath': cover},
      attemptId: attemptId,
    );
  }

  /// 本地曲目没有内嵌/同名 lrc/系统资料库歌词时，按歌名+歌手+时长去在线音源匹配；
  Future<LyricDocument> _loadLocalOnlineLyric(Track track) async {
    final title = track.title.trim();
    final artist = track.artist.trim();
    if (title.isEmpty || artist.isEmpty) return const LyricDocument.empty();
    final cacheKey = '${track.id}|$title|$artist';
    final cached = _localOnlineLyrics[cacheKey];
    if (cached != null) return cached;
    try {
      final fetch = await ref
          .read(musicCatalogProvider)
          .resolveLyric(track)
          .timeout(const Duration(seconds: 8));
      final doc = fetch == null
          ? const LyricDocument.empty()
          : parseLyricResilient(fetch.raw, format: fetch.format);
      _localOnlineLyrics[cacheKey] = doc;
      return doc;
    } catch (error) {
      KesongLog.instance.info(
        'lyrics',
        'lyrics.local.fallback_failed',
        message: '本地曲目在线补歌词失败，保持空歌词',
        fields: <String, Object?>{'title': title, 'error': '$error'},
      );
      return const LyricDocument.empty();
    }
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
  int? _nextAutoSkipIndex(Track failed, {bool markFailed = true}) {
    if (markFailed) _failedTrackIds.add(failed.id);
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

  /// 上游已明确给出业务结论（会员墙、版权/无数据、脚本明确无可用地址等）：
  bool _isDefinitiveUpstreamReject(String message, List<String> trace) {
    const markers = <String>[
      '会员',
      'VIP',
      'vip',
      '无数据',
      '版权',
      '未配置',
      '@hyw_key',
      '104003',
      '没找到匹配',
      '没给播放地址',
      '洛雪脚本未返回可用播放地址',
    ];
    bool hit(String text) => markers.any(text.contains);
    if (hit(message)) return true;
    return trace.take(8).any(hit);
  }

  /// 只有「正在播放且不在缓冲」才让时钟按真实时间插值。
  void _syncClockPlaying() {
    _clock.setPlaying(
      state.status == PlaybackStatus.playing && !state.buffering,
    );
  }

  void _disarmBufferingWatchdog() {
    _bufferingWatchdog?.cancel();
    _bufferingWatchdog = null;
    _bufferingArmedAt = null;
  }

  void _resetBufferingRetryState() {
    _bufferingRetryTimer?.cancel();
    _bufferingRetryTimer = null;
    _bufferingRetryAttempt = 0;
    _bufferingRecoveryInFlight = false;
  }

  /// 已起播后的持续缓冲看门狗；起播阶段交给 startup watchdog，本地文件不参与。
  void _armBufferingWatchdogIfNeeded() {
    _bufferingWatchdog?.cancel();
    _bufferingWatchdog = null;
    _bufferingArmedAt = null;
    if (!state.buffering || _startupPending) return;
    final track = state.track;
    if (track == null || track.source.id == MusicSource.local.id) return;
    final token = _loadToken;
    _bufferingBaseline = _clock.position;
    _bufferingArmedAt = DateTime.now();
    final timeout = ref.read(playbackBufferingStallTimeoutProvider);
    _bufferingWatchdog = Timer(
      timeout,
      () => _onBufferingWatchdogTimeout(token),
    );
  }

  void _onBufferingWatchdogTimeout(int token) {
    _bufferingWatchdog = null;
    if (token != _loadToken ||
        !state.buffering ||
        _startupPending ||
        state.track == null) {
      return;
    }
    final track = state.track!;
    if (track.source.id == MusicSource.local.id) return;
    // 期间仍有超过 0.5 秒的真实前进，说明只是网络慢但在恢复，重新计时。
    if (_clock.position > _bufferingBaseline + 0.5) {
      _armBufferingWatchdogIfNeeded();
      return;
    }
    final armedAt = _bufferingArmedAt;
    _bufferingArmedAt = null;
    _rememberActiveStreamFailure();
    KesongLog.instance.warn(
      'playback',
      'playback.buffering.timeout',
      message: '播放中缓冲超时，判定音频流卡死',
      fields: <String, Object?>{
        'title': track.title,
        'ref': track.ref,
        'position': _clock.position,
        'elapsedMs': armedAt == null
            ? null
            : DateTime.now().difference(armedAt).inMilliseconds,
        'host': _activeStreamHost,
        'resolver': state.resolverName,
        'bitrate': state.playbackBitrate,
      },
      attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
    );
    _queueBufferingRetry(track, _clock.position, reason: '缓冲超时');
  }

  /// 缓冲卡住/重试失败后的统一兜底：只重试当前曲，不自动切歌；
  void _queueBufferingRetry(
    Track track,
    double resumeAt, {
    required String reason,
  }) {
    _disarmStartupWatchdog();
    _disarmBufferingWatchdog();
    _bufferingRetryTimer?.cancel();
    _bufferingRetryTimer = null;
    _bufferingRecoveryInFlight = false;
    _clock.setPlaying(false);
    _stopSaveTimer();

    final retryDelays = ref.read(playbackBufferingRetryDelaysProvider);
    if (_bufferingRetryAttempt >= retryDelays.length) {
      KesongLog.instance.warn(
        'playback',
        'playback.buffering.give_up',
        message: '缓冲多次原地重试仍失败，停在本曲等待用户手动重试',
        fields: <String, Object?>{
          'title': track.title,
          'ref': track.ref,
          'attempts': _bufferingRetryAttempt,
          'position': resumeAt,
          'reason': reason,
          'host': _activeStreamHost,
        },
        attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
      );
      _setError('音频缓冲超时，多次重试仍失败，请检查网络后点击播放重试');
      return;
    }

    final delay = retryDelays[_bufferingRetryAttempt];
    _bufferingRetryAttempt += 1;
    KesongLog.instance.info(
      'playback',
      'playback.buffering.retry_wait',
      message: '缓冲未能恢复，稍后原地重试当前曲',
      fields: <String, Object?>{
        'title': track.title,
        'ref': track.ref,
        'attempt': _bufferingRetryAttempt,
        'maxAttempts': retryDelays.length,
        'delayMs': delay.inMilliseconds,
        'position': resumeAt,
        'reason': reason,
        'host': _activeStreamHost,
      },
      attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
    );
    state = state.copyWith(
      status: PlaybackStatus.loading,
      buffering: false,
      errorMessage: null,
      resolveNote: null,
    );
    final token = _loadToken;
    final trackId = track.id;
    _bufferingRetryTimer = Timer(delay, () {
      _bufferingRetryTimer = null;
      if (token != _loadToken || !ref.mounted) return;
      final current = state.track;
      if (current == null || current.id != trackId) return;
      if (state.status == PlaybackStatus.paused ||
          state.status == PlaybackStatus.idle ||
          state.status == PlaybackStatus.error) {
        return;
      }
      _bufferingRecoveryInFlight = true;
      unawaited(
        _loadAndPlay(
          current,
          startAt: resumeAt > 0.2 ? resumeAt : 0,
          autoPlay: true,
          bufferingRecovery: true,
        ),
      );
    });
  }

  /// 取流/播放失败：队列里还有下一首时先原地重试一次，仍失败才自动跳过；
  Future<void> _handlePlaybackFailure(
    String message, {
    int? token,
    List<String> trace = const <String>[],
    String? failedResolverName,
    double? resumeAt,
  }) async {
    if (token != null && token != _loadToken) return;
    // 正在等待缓冲重试定时器期间，忽略旧流滞后的错误事件，避免重复计数或误跳歌。
    if (_bufferingRetryTimer != null) return;
    _disarmStartupWatchdog();
    _disarmBufferingWatchdog();
    _clock.setPlaying(false);
    _stopSaveTimer();
    if (_bufferingRecoveryInFlight) {
      _bufferingRecoveryInFlight = false;
      final recovering = state.track;
      if (recovering == null) {
        _resetBufferingRetryState();
        _setError(message);
        return;
      }
      _queueBufferingRetry(recovering, _clock.position, reason: message);
      return;
    }
    final failed = state.track;
    if (failed != null && failed.source.id == MusicSource.local.id) {
      // 本地文件损坏或无法解码时停在本曲报错，不进入在线重试与自动换源。
      _setError('本地文件无法播放：$message');
      return;
    }
    final failedAttemptId = _activeAttemptId;
    final log = KesongLog.instance;
    // 播放内核加载失败时记住本次实际使用的解析器，原地重试跳过它，
    // 避免同一首反复选中返回坏链/加密流的解析器（如洛雪脚本返回 mgg）。
    final resolverToSkip = failedResolverName ?? state.resolverName;
    final retrySkipResolvers = <String>{
      if (resolverToSkip != null &&
          resolverToSkip.isNotEmpty &&
          resolverToSkip != '离线缓存')
        resolverToSkip,
    };
    // 上游接口正在风控冷却/限流时，不做隔几百毫秒的原地整链重打（避免继续给上游加压）；
    // 直接在下方走跳下一首逻辑，由新曲目或后续冷却结束后的播放自然恢复。
    final throttleLines = trace
        .where(isUpstreamThrottleMessage)
        .take(2)
        .toList(growable: false);
    final throttled =
        isUpstreamThrottleMessage(message) || throttleLines.isNotEmpty;
    if (failed != null &&
        !_retriedTrackIds.contains(failed.id) &&
        throttled &&
        _nextAutoSkipIndex(failed, markFailed: false) != null) {
      log.info(
        'playback',
        'playback.retry.skip_throttle',
        message: '检测到上游风控冷却，跳过原地重试直接换歌',
        fields: <String, Object?>{
          'title': failed.title,
          'ref': failed.ref,
          'reason': isUpstreamThrottleMessage(message)
              ? message
              : throttleLines.first,
        },
        attemptId: failedAttemptId.isEmpty ? null : failedAttemptId,
      );
    }
    final definitiveReject = _isDefinitiveUpstreamReject(message, trace);
    if (failed != null &&
        !_retriedTrackIds.contains(failed.id) &&
        !throttled &&
        definitiveReject &&
        _nextAutoSkipIndex(failed, markFailed: false) != null) {
      log.info(
        'playback',
        'playback.retry.skip_definitive',
        message: '上游已明确返回会员/无数据等业务失败，跳过原地重试直接换歌',
        fields: <String, Object?>{
          'title': failed.title,
          'ref': failed.ref,
          'reason': message,
        },
        attemptId: failedAttemptId.isEmpty ? null : failedAttemptId,
      );
    }
    if (failed != null &&
        !_retriedTrackIds.contains(failed.id) &&
        !throttled &&
        !definitiveReject &&
        _nextAutoSkipIndex(failed, markFailed: false) != null) {
      _retriedTrackIds.add(failed.id);
      final delay = ref.read(playbackRetryDelayProvider);
      log.warn(
        'playback',
        'playback.retry',
        message: message,
        fields: <String, Object?>{
          'title': failed.title,
          'ref': failed.ref,
          'source': failed.source.id,
          'delayMs': delay.inMilliseconds,
          'queueLength': state.queue.length,
          if (retrySkipResolvers.isNotEmpty)
            'skipResolvers': retrySkipResolvers.toList(growable: false),
          'startAt': resumeAt == null ? 0.0 : (resumeAt * 10).round() / 10,
        },
        attemptId: failedAttemptId.isEmpty ? null : failedAttemptId,
      );
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (token != null && token != _loadToken) return;
      if (state.track?.id != failed.id) return;
      state = state.copyWith(
        status: PlaybackStatus.loading,
        buffering: false,
        errorMessage: null,
        resolveNote: null,
      );
      await _loadAndPlay(
        failed,
        startAt: resumeAt ?? 0,
        autoPlay: true,
        retryOf: failedAttemptId,
        skipResolverNames: retrySkipResolvers,
      );
      return;
    }
    final nextIndex = failed == null ? null : _nextAutoSkipIndex(failed);
    if (nextIndex != null) {
      final nextTrack = state.queue[nextIndex];
      log.error(
        'playback',
        'playback.skip',
        message: message,
        fields: <String, Object?>{
          'title': failed?.title,
          'ref': failed?.ref,
          'source': failed?.source.id,
          'nextIndex': nextIndex,
          'nextTitle': nextTrack.title,
          'nextRef': nextTrack.ref,
          'failedInRound': _failedTrackIds.length,
          'queueLength': state.queue.length,
        },
        attemptId: failedAttemptId.isEmpty ? null : failedAttemptId,
      );
      state = state.copyWith(
        index: nextIndex,
        status: PlaybackStatus.loading,
        buffering: false,
        errorMessage: null,
        resolveNote: null,
      );
      await _loadAndPlay(
        nextTrack,
        startAt: 0,
        autoPlay: true,
        retryOf: failedAttemptId,
      );
      return;
    }
    log.error(
      'playback',
      'playback.stop',
      message: message,
      fields: <String, Object?>{
        'title': failed?.title,
        'ref': failed?.ref,
        'source': failed?.source.id,
        'failedInRound': _failedTrackIds.length,
        'queueLength': state.queue.length,
      },
      attemptId: failedAttemptId.isEmpty ? null : failedAttemptId,
    );
    _setError(message);
  }

  void _setError(String message) {
    _disarmBufferingWatchdog();
    _resetBufferingRetryState();
    _clock.setPlaying(false);
    _stopSaveTimer();
    state = state.copyWith(
      status: PlaybackStatus.error,
      buffering: false,
      errorMessage: message,
    );
  }

  // MARK: - 起播看门狗与坏直链兜底

  static String _streamIdentity(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return trimmed;
    return '${uri.host}${uri.path}';
  }

  void _disarmStartupWatchdog({bool clearPending = true}) {
    _startupWatchdog?.cancel();
    _startupWatchdog = null;
    if (clearPending) {
      _startupPending = false;
      _startupReadySeen = false;
      _startupPlayingSeen = false;
      _startupLastEventPosition = null;
      _startupArmedAt = null;
    }
  }

  void _armStartupWatchdog({required int token, required double baseline}) {
    if (token != _loadToken) return;
    _startupPending = true;
    _startupToken = token;
    _startupAttemptId = _activeAttemptId;
    _startupBaseline = baseline;
    _startupReadySeen = false;
    _startupPlayingSeen = false;
    _startupLastEventPosition = null;
    _startupArmedAt = DateTime.now();
    _scheduleStartupWatchdog();
  }

  void _scheduleStartupWatchdog() {
    _startupWatchdog?.cancel();
    final token = _startupToken;
    final timeout = ref.read(playbackStartupTimeoutProvider);
    _startupWatchdog = Timer(timeout, () => _onStartupWatchdogTimeout(token));
  }

  void _confirmStartupStarted(double position, {required String confirmedBy}) {
    if (!_startupPending) return;
    _startupPending = false;
    _startupWatchdog?.cancel();
    _startupWatchdog = null;
    final armedAt = _startupArmedAt;
    _startupArmedAt = null;
    _startupPlayingSeen = false;
    _startupLastEventPosition = null;
    _resetBufferingRetryState();
    if (state.buffering) _armBufferingWatchdogIfNeeded();
    KesongLog.instance.info(
      'playback',
      'playback.engine.started',
      message: confirmedBy == 'playing' ? '播放内核回报正在播放，确认起播' : '播放内核开始输出播放进度',
      fields: <String, Object?>{
        'title': state.track?.title,
        'position': position,
        'confirmedBy': confirmedBy,
        'elapsedMs': armedAt == null
            ? null
            : DateTime.now().difference(armedAt).inMilliseconds,
        'host': _activeStreamHost,
        'bitrate': state.playbackBitrate,
      },
      attemptId: _startupAttemptId.isEmpty ? null : _startupAttemptId,
    );
  }

  /// ready 且不在缓冲时，原生明确回报过 playing=true 即可确认起播；
  void _maybeConfirmStartupByNativePlaying() {
    if (!_startupPending ||
        _startupToken != _loadToken ||
        state.status != PlaybackStatus.playing) {
      return;
    }
    if (!_startupPlayingSeen || !_startupReadySeen || state.buffering) {
      return;
    }
    _confirmStartupStarted(
      _startupLastEventPosition ?? _clock.position,
      confirmedBy: 'playing',
    );
  }

  void _onStartupProgress(double position, {bool playing = false}) {
    if (!_startupPending ||
        _startupToken != _loadToken ||
        state.status != PlaybackStatus.playing) {
      return;
    }
    _startupLastEventPosition = position;
    if (playing) _startupPlayingSeen = true;
    if (position > _startupBaseline + 0.12) {
      _confirmStartupStarted(position, confirmedBy: 'progress');
      return;
    }
    _maybeConfirmStartupByNativePlaying();
  }

  void _onStartupWatchdogTimeout(int token) {
    _startupWatchdog = null;
    if (!_startupPending ||
        token != _loadToken ||
        token != _startupToken ||
        state.track == null) {
      return;
    }
    // 系统打断或用户暂停时先不计失败；等原生恢复 playing 后会重新计时。
    if (state.status != PlaybackStatus.playing) return;
    _startupPending = false;
    _startupPlayingSeen = false;
    _startupLastEventPosition = null;
    final armedAt = _startupArmedAt;
    _startupArmedAt = null;
    _rememberActiveStreamFailure();
    KesongLog.instance.warn(
      'playback',
      'playback.startup.timeout',
      message: '取流成功但迟迟没有声音，判定音频流起播失败',
      fields: <String, Object?>{
        'title': state.track?.title,
        'ref': state.track?.ref,
        'elapsedMs': armedAt == null
            ? null
            : DateTime.now().difference(armedAt).inMilliseconds,
        'position': _clock.position,
        'ready': _startupReadySeen,
        'buffering': state.buffering,
        'host': _activeStreamHost,
        'bitrate': state.playbackBitrate,
        'resolver': state.resolverName,
      },
      attemptId: _startupAttemptId.isEmpty ? null : _startupAttemptId,
    );
    // 若内核已就绪且不在缓冲，时钟已推进这么多秒，说明很可能只是没收到进度事件
    // （例如 iOS 后台不推 20Hz 进度）；重试时从当前进度续播，避免用户听到从头重放。
    final clockPos = _clock.position;
    final total = state.duration > 0 ? state.duration : _clock.duration;
    final canResume =
        _startupReadySeen &&
        !state.buffering &&
        clockPos > 0.2 &&
        (total <= 0 || clockPos < total - 0.5);
    unawaited(
      _handlePlaybackFailure(
        '音频流加载超时，未开始播放',
        token: token,
        resumeAt: canResume ? clockPos : null,
      ),
    );
  }

  void _rememberActiveStreamFailure() {
    final key = _activeStreamKey;
    if (key == null || key.isEmpty) return;
    if (!_failedStreamKeys.add(key)) return;
    _failedStreamKeyOrder.add(key);
    while (_failedStreamKeyOrder.length > 64) {
      _failedStreamKeys.remove(_failedStreamKeyOrder.removeAt(0));
    }
  }

  ResolvedPlay _preferBackupIfFailed(ResolvedPlay resolved) {
    final play = resolved.url;
    if (play.backupUrls.isEmpty) return resolved;
    if (!_failedStreamKeys.contains(_streamIdentity(play.url))) return resolved;
    for (final backup in play.backupUrls) {
      final backupKey = _streamIdentity(backup);
      if (backupKey.isEmpty || _failedStreamKeys.contains(backupKey)) continue;
      final remaining = play.backupUrls
          .where((item) => item != backup)
          .toList(growable: false);
      KesongLog.instance.warn(
        'playback',
        'playback.stream.switch_backup',
        message: '主地址之前拉流失败，重试改用备用地址',
        fields: <String, Object?>{
          'title': state.track?.title,
          'host': Uri.tryParse(backup)?.host,
          'backupCount': remaining.length,
        },
        attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
      );
      return resolved.copyWith(
        url: PlayUrl(
          url: backup,
          format: play.format,
          bitrate: play.bitrate,
          headers: play.headers,
          partial: play.partial,
          backupUrls: remaining,
          lineSource: play.lineSource,
          lineLabel: play.lineLabel,
        ),
      );
    }
    return resolved;
  }

  // MARK: - 原生事件

  void _onEngineEvent(EngineEvent event) {
    // 缓冲重试等待期间停用的是旧流，旧流滞后事件可能把状态或时钟重新带跑；
    // 等定时器触发后由新一次 _loadAndPlay 重新接管。
    if (_bufferingRetryTimer != null) return;
    switch (event) {
      case EngineStateEvent():
        _handleStateEvent(event);
      case EngineTimeEvent():
        // 断点恢复后尚未点播时，原生会话已连上但还没有媒体项，会周期性推出
        // position=0；不能让它覆盖 _restoreSession 写入的断点位置。
        if (state.status == PlaybackStatus.idle) break;
        _clock.syncPosition(event.position, duration: event.duration);
        if (event.duration > 0 &&
            (state.duration <= 0 ||
                (state.duration - event.duration).abs() > 0.8)) {
          state = state.copyWith(duration: event.duration);
          _backfillCacheDuration(event.duration);
        }
        _onStartupProgress(event.position, playing: event.playing);
        // 缓冲期间原生若仍在吐前进的时间（说明没完全卡死），重新给看门狗计时。
        if (state.buffering &&
            !_startupPending &&
            _bufferingWatchdog != null &&
            _clock.position > _bufferingBaseline + 0.5) {
          _armBufferingWatchdogIfNeeded();
        }
        _maybePrefetchNext(
          position: event.position,
          duration: event.duration > 0 ? event.duration : state.duration,
        );
      case EngineBufferingEvent():
        if (state.buffering != event.buffering) {
          state = state.copyWith(buffering: event.buffering);
          // 缓冲时冻结时钟插值：内核卡死期间可能不再推时间事件，
          // 不冻结的话进度条会按真实时间一路空走。
          _syncClockPlaying();
          KesongLog.instance.info(
            'playback',
            'playback.engine.buffering',
            message: event.buffering ? '音频缓冲不足，开始等待数据' : '音频缓冲恢复',
            fields: <String, Object?>{
              'title': state.track?.title,
              'buffering': event.buffering,
              'position': _clock.position,
              'startupPending': _startupPending,
              'host': _activeStreamHost,
            },
            attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
          );
          if (!event.buffering) {
            _disarmBufferingWatchdog();
            _resetBufferingRetryState();
            _maybeConfirmStartupByNativePlaying();
          } else {
            _armBufferingWatchdogIfNeeded();
          }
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
        // 打断暂停/恢复由 AVPlayer 原生处理，状态通过原生 state 事件同步；
        // 这里只记诊断日志，绝不再调用 toggle/play，避免把已自动恢复的播放又暂停。
        if (event.began) {
          KesongLog.instance.info(
            'playback',
            'playback.interruption.begin',
            message: '播放被系统音频打断',
            fields: <String, Object?>{
              'wasPlaying': event.wasPlaying,
              'status': state.status.name,
            },
            attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
          );
        } else {
          KesongLog.instance.info(
            'playback',
            'playback.interruption.end',
            message: event.resumed ? '打断结束，恢复播放' : '打断结束，保持暂停',
            fields: <String, Object?>{
              'nativeShouldResume': event.shouldResume,
              'resumed': event.resumed,
              'status': state.status.name,
            },
            attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
          );
        }
    }
  }

  void _backfillCacheDuration(double duration) {
    final track = state.track;
    if (track == null || duration <= 1) return;
    unawaited(_cache.backfillDuration(track.id, duration));
  }

  void _handleStateEvent(EngineStateEvent event) {
    final log = KesongLog.instance;
    switch (event.state) {
      case 'ready':
        _startupReadySeen = _startupReadySeen || _startupPending;
        if (event.duration != null &&
            event.duration! > 0 &&
            (state.duration - event.duration!).abs() > 0.3) {
          state = state.copyWith(duration: event.duration);
          _backfillCacheDuration(event.duration!);
        }
        _clock.setDuration(event.duration ?? state.duration);
        if (state.track != null) {
          final armedAt = _startupArmedAt;
          log.info(
            'playback',
            'playback.engine.ready',
            message: '播放内核真正就绪',
            fields: <String, Object?>{
              'title': state.track?.title,
              'durationMs': event.duration == null
                  ? null
                  : (event.duration! * 1000).round(),
              'waitingForStartup': _startupPending,
              'elapsedMs': armedAt == null
                  ? null
                  : DateTime.now().difference(armedAt).inMilliseconds,
              'host': _activeStreamHost,
            },
            attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
          );
        }
        _maybeConfirmStartupByNativePlaying();
      case 'playing':
        if (state.status != PlaybackStatus.playing) {
          state = state.copyWith(status: PlaybackStatus.playing);
          // 原生自动续播（如 iOS 打断结束）或系统自动恢复焦点时，重启断点保存计时。
          _startSaveTimer();
          if (_startupPending &&
              _startupWatchdog == null &&
              _startupToken == _loadToken) {
            _scheduleStartupWatchdog();
          }
        }
        _syncClockPlaying();
        if (state.buffering) _armBufferingWatchdogIfNeeded();
        _maybeConfirmStartupByNativePlaying();
      case 'paused':
        _clock.setPlaying(false);
        if (state.status == PlaybackStatus.playing) {
          // 打断/系统暂停期间不算起播超时，等恢复 playing 后再继续看门狗；
          // 用户主动暂停走 toggle()，会直接清掉 _startupPending。
          _startupWatchdog?.cancel();
          _startupWatchdog = null;
          state = state.copyWith(status: PlaybackStatus.paused);
          _stopSaveTimer();
          unawaited(_saveSession());
        }
        // 安卓缓冲时也会回报 isPlaying=false；这时缓冲标志还在，
        // 不能把播放中缓冲超时看门狗停掉，等缓冲恢复或超时处理。
        if (!state.buffering) _disarmBufferingWatchdog();
      case 'stopped':
        _disarmStartupWatchdog();
        _disarmBufferingWatchdog();
        _resetBufferingRetryState();
        _clock.setPlaying(false);
        _clock.reset();
        _stopSaveTimer();
        state = const PlayerState();
      case 'error':
        if (state.track != null && state.status != PlaybackStatus.error) {
          _disarmStartupWatchdog();
          _rememberActiveStreamFailure();
          final message = event.message ?? '音频加载失败';
          log.error(
            'playback',
            'playback.engine.event.error',
            message: message,
            fields: <String, Object?>{
              'title': state.track?.title,
              'ref': state.track?.ref,
              'bitrate': state.playbackBitrate,
              'host': _activeStreamHost,
              'resolver': state.resolverName,
            },
            attemptId: _activeAttemptId.isEmpty ? null : _activeAttemptId,
          );
          unawaited(_handlePlaybackFailure(message));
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
    final isFm = state.queueOrigin == 'fm';
    // 单曲循环，以及只有一首歌时的列表循环/随机播放，都是从头重播本曲。
    // 电台队列不循环旧歌：放完最后一首就停在结尾，由 FM 控制器补下一首。
    if (!isFm &&
        (state.mode == PlayMode.repeatOne ||
            (state.queue.length == 1 && state.mode != PlayMode.order))) {
      await _restartCurrent();
      return;
    }
    if (state.queue.isEmpty) return;
    final hasNext = isFm
        ? state.index + 1 < state.queue.length
        : switch (state.mode) {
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

  /// 原生播完当前曲后从头重播（循环场景）。seek 与 play 失败都要收口成错误态，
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
        'queueOrigin': state.queueOrigin,
        'pinnedQuality': <String, String>{
          for (final entry in state.pinnedQuality.entries)
            entry.key: entry.value.name,
        },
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
      final parsedTrack = Track.fromJson(data['track']);
      if (parsedTrack == null) return;
      var track = parsedTrack;
      final rawQueue = data['queue'];
      final queue = <Track>[];
      if (rawQueue is List) {
        for (final item in rawQueue) {
          final parsed = Track.fromJson(item);
          if (parsed != null) queue.add(parsed);
        }
      }
      // iOS 容器路径变化后重挂本地曲目路径（Android / 测试返回 null 时原样不动）。
      final docsRoot = await readLocalMusicDocumentsRoot();
      if (docsRoot != null && docsRoot.isNotEmpty) {
        final coverDir = await readLocalMusicCoverCacheDir() ?? '';
        track = rebaseLocalTrackData(track, docsRoot, coverDir);
        for (var i = 0; i < queue.length; i++) {
          queue[i] = rebaseLocalTrackData(queue[i], docsRoot, coverDir);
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
      final originRaw = data['queueOrigin'];
      final queueOrigin = originRaw is String && originRaw.isNotEmpty
          ? originRaw
          : 'normal';
      var restoredPins = const <String, AudioQualityPreference>{};
      final pinnedRaw = data['pinnedQuality'];
      if (queueOrigin == 'search' && pinnedRaw is Map) {
        final ids = queue.map((item) => item.id).toSet();
        final pins = <String, AudioQualityPreference>{};
        for (final entry in pinnedRaw.entries) {
          final key = entry.key;
          if (key is! String || !ids.contains(key)) continue;
          final pref = AudioQualityPreference.tryFromName(entry.value);
          if (pref != null) pins[key] = pref;
        }
        if (pins.isNotEmpty) {
          restoredPins = Map<String, AudioQualityPreference>.unmodifiable(pins);
        }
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
        queueOrigin: queueOrigin,
        pinnedQuality: restoredPins,
        qualityOrigin: PlaybackQualityOrigin.global,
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
