import '../models/lyric.dart';

/// 原生内核 → Dart 的事件。
sealed class EngineEvent {
  const EngineEvent();
}

class EngineStateEvent extends EngineEvent {
  const EngineStateEvent(this.state, {this.message, this.duration});

  /// ready / playing / paused / ended / error / stopped / loading
  final String state;
  final String? message;
  final double? duration;
}

class EngineTimeEvent extends EngineEvent {
  const EngineTimeEvent({
    required this.position,
    required this.duration,
    required this.playing,
  });

  final double position;
  final double duration;
  final bool playing;
}

class EngineBufferingEvent extends EngineEvent {
  const EngineBufferingEvent(this.buffering);

  final bool buffering;
}

class EngineEndedEvent extends EngineEvent {
  const EngineEndedEvent();
}

class EngineRemoteEvent extends EngineEvent {
  const EngineRemoteEvent(this.action);

  /// next / prev
  final String action;
}

class EngineInterruptionEvent extends EngineEvent {
  const EngineInterruptionEvent({
    required this.began,
    this.wasPlaying = false,
    this.shouldResume = false,
    this.resumed = false,
  });

  final bool began;
  final bool wasPlaying;
  final bool shouldResume;

  /// 原生在打断结束时是否已恢复播放（用于日志核验后台续播）。
  final bool resumed;
}

/// 原生执行一次 seek 后的真实落点回执，用于检测不支持 Range 的流退回 0 重播。
class PlayerSeekOutcome {
  const PlayerSeekOutcome({
    required this.target,
    required this.position,
    required this.finished,
    required this.elapsedMs,
  });

  factory PlayerSeekOutcome.fromMap(Map<Object?, Object?> map) {
    double asDouble(Object? v, double fallback) =>
        v is num && v.isFinite ? v.toDouble() : fallback;
    final target = asDouble(map['target'], 0);
    return PlayerSeekOutcome(
      target: target,
      position: asDouble(map['position'], target),
      finished: map['finished'] != false,
      elapsedMs: map['elapsedMs'] is num
          ? (map['elapsedMs'] as num).round()
          : 0,
    );
  }

  final double target;
  final double position;
  final bool finished;
  final int elapsedMs;
}

class PlayerEngineException implements Exception {
  const PlayerEngineException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LoadRequest {
  const LoadRequest({
    required this.url,
    required this.title,
    required this.artist,
    this.album = '',
    this.cover = '',
    this.duration = 0,
    this.headers = const <String, String>{},
    this.rate = 1.0,
    this.startAt = 0,
  });

  final String url;
  final String title;
  final String artist;
  final String album;
  final String cover;
  final double duration;
  final Map<String, String> headers;
  final double rate;

  /// 加载后的起始播放位置（秒）；断点续播时由原生在加载媒体项时直接带上，避免 seek 早于就绪被丢弃。
  final double startAt;

  Map<String, Object?> toMap() => <String, Object?>{
    'url': url,
    'title': title,
    'artist': artist,
    'album': album,
    'cover': cover,
    'duration': duration,
    'headers': headers,
    'rate': rate,
    'startAt': startAt,
  };
}

/// 后台静音预加载并无缝换流（crossfade）的结果。
///
/// 未就绪、超时、时长不一致或用户在原生侧干预时，主播放流不会被触碰，
/// 返回 `switched == false` 与对应 `reason`。
class SeamlessSwitchResult {
  const SeamlessSwitchResult({
    required this.switched,
    required this.position,
    this.reason = '',
  });

  factory SeamlessSwitchResult.fromMap(Map<Object?, Object?> map) {
    final pos = map['position'];
    return SeamlessSwitchResult(
      switched: map['switched'] == true,
      position: pos is num && pos.isFinite ? pos.toDouble() : 0,
      reason: '${map['reason'] ?? ''}',
    );
  }

  final bool switched;

  /// 换流完成时刻原生播放头的实际位置（秒）。
  final double position;
  final String reason;
}

class LyricCue {
  const LyricCue({required this.time, required this.text});

  final double time;
  final String text;

  Map<String, Object?> toMap() => <String, Object?>{'t': time, 'text': text};
}

/// 播放内核接口：生产环境是 iOS 原生 AVPlayer 桥；测试注入 Fake。
abstract class PlayerEngine {
  Stream<EngineEvent> get events;

  Future<void> load(LoadRequest request);

  /// 后台静音预加载目标流并对齐进度后无缝换流（交叉淡入淡出）。
  /// 默认实现为不支持（返回 `unsupported`），原生内核覆写。
  Future<SeamlessSwitchResult> switchWithPreload(
    LoadRequest request, {
    Duration timeout = const Duration(seconds: 8),
  }) {
    return Future<SeamlessSwitchResult>.value(
      const SeamlessSwitchResult(
        switched: false,
        position: 0,
        reason: 'unsupported',
      ),
    );
  }

  Future<void> play();
  Future<void> pause();
  Future<void> toggle();
  Future<PlayerSeekOutcome> seek(double seconds);
  Future<void> setRate(double rate);
  Future<void> stop();

  /// 把整首歌词交给原生，由原生按播放位置推给锁屏/蓝牙/车机。
  Future<void> setLyricCues(
    List<LyricCue> cues, {
    required double offset,
    required bool share,
  });

  Future<void> dispose();
}

/// 把解析后的歌词转成给原生的精简时间轴。
List<LyricCue> cuesFromLyric(LyricDocument lyric) {
  return lyric.lines
      .map((line) => LyricCue(time: line.time, text: line.text))
      .toList(growable: false);
}
