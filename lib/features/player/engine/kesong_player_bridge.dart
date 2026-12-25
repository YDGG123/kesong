import 'dart:async';

import 'package:flutter/services.dart';

import 'player_engine.dart';

/// iOS 原生播放内核的 Flutter 桥（MethodChannel + EventChannel）。
class KesongPlayerBridge implements PlayerEngine {
  KesongPlayerBridge({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _method =
          methodChannel ?? const MethodChannel('com.yd.kesong.music/player'),
      _eventChannel =
          eventChannel ??
          const EventChannel('com.yd.kesong.music/player_events');

  final MethodChannel _method;
  final EventChannel _eventChannel;
  final StreamController<EngineEvent> _events =
      StreamController<EngineEvent>.broadcast();
  StreamSubscription<dynamic>? _subscription;
  bool _listening = false;

  @override
  Stream<EngineEvent> get events {
    _ensureListening();
    return _events.stream;
  }

  void _ensureListening() {
    if (_listening) return;
    _listening = true;
    _subscription = _eventChannel.receiveBroadcastStream().listen(
      (raw) {
        final event = _decodeEvent(raw);
        if (event != null) _events.add(event);
      },
      onError: (Object error) {
        _events.add(EngineStateEvent('error', message: '播放内核连接失败：$error'));
      },
      cancelOnError: false,
    );
  }

  EngineEvent? _decodeEvent(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<Object?, Object?>.from(raw);
    switch (map['type']) {
      case 'state':
        final duration = map['duration'];
        return EngineStateEvent(
          '${map['state'] ?? ''}',
          message: map['message'] as String?,
          duration: duration is num ? duration.toDouble() : null,
        );
      case 'time':
        final pos = map['position'];
        final dur = map['duration'];
        return EngineTimeEvent(
          position: pos is num && pos.isFinite ? pos.toDouble() : 0,
          duration: dur is num && dur.isFinite ? dur.toDouble() : 0,
          playing: map['playing'] == true,
        );
      case 'buffering':
        return EngineBufferingEvent(map['buffering'] == true);
      case 'ended':
        return const EngineEndedEvent();
      case 'remote':
        return EngineRemoteEvent('${map['action'] ?? ''}');
      case 'interruption':
        return EngineInterruptionEvent(
          began: map['began'] == true,
          wasPlaying: map['wasPlaying'] == true,
          shouldResume: map['shouldResume'] == true,
          resumed: map['resumed'] == true,
        );
      default:
        return null;
    }
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _method.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw const PlayerEngineException('当前设备尚未接入原生播放内核');
    } on PlatformException catch (error) {
      throw PlayerEngineException(error.message ?? '播放内核出错');
    }
  }

  @override
  Future<void> load(LoadRequest request) async {
    await _invoke<void>('load', request.toMap());
  }

  @override
  Future<SeamlessSwitchResult> switchWithPreload(
    LoadRequest request, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final raw = await _invoke<Map<dynamic, dynamic>>(
      'switchWithPreload',
      <String, Object?>{
        ...request.toMap(),
        'timeoutMs': timeout.inMilliseconds,
      },
    );
    if (raw == null) {
      return const SeamlessSwitchResult(
        switched: false,
        position: 0,
        reason: 'empty-result',
      );
    }
    return SeamlessSwitchResult.fromMap(Map<Object?, Object?>.from(raw));
  }

  @override
  Future<void> play() async {
    await _invoke<void>('play');
  }

  @override
  Future<void> pause() async {
    await _invoke<void>('pause');
  }

  @override
  Future<void> toggle() async {
    await _invoke<void>('toggle');
  }

  @override
  Future<PlayerSeekOutcome> seek(double seconds) async {
    final raw = await _invoke<Map<dynamic, dynamic>>('seek', <String, Object?>{
      'position': seconds,
    });
    if (raw == null) {
      return PlayerSeekOutcome(
        target: seconds,
        position: seconds,
        finished: true,
        elapsedMs: 0,
      );
    }
    return PlayerSeekOutcome.fromMap(Map<Object?, Object?>.from(raw));
  }

  @override
  Future<void> setRate(double rate) async {
    await _invoke<void>('setRate', <String, Object?>{'rate': rate});
  }

  @override
  Future<void> stop() async {
    await _invoke<void>('stop');
  }

  @override
  Future<void> setLyricCues(
    List<LyricCue> cues, {
    required double offset,
    required bool share,
  }) async {
    await _invoke<void>('setLyricLines', <String, Object?>{
      'lines': cues.map((cue) => cue.toMap()).toList(growable: false),
      'offset': offset,
      'share': share,
    });
  }

  @override
  Future<void> dispose() async {
    await _subscription?.cancel();
    await _events.close();
  }
}
