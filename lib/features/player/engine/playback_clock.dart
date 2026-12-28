import 'package:flutter/foundation.dart';

/// 播放时钟：原生每 0.05s 给一次基准，Dart 侧按帧插值到当前位置。
///
/// 歌词自绘和进度条都读它，避免每个帧都跨平台取时间，也避免为了进度
/// 频繁刷新 Riverpod 整页状态。
class PlaybackClock extends ChangeNotifier {
  PlaybackClock({int Function()? nowMicros})
    : _nowMicros = nowMicros ?? _defaultNow;

  static final Stopwatch _stopwatch = Stopwatch()..start();
  static int _defaultNow() => _stopwatch.elapsedMicroseconds;

  final int Function() _nowMicros;

  double _anchorPosition = 0;
  int _anchorMicros = 0;
  double _rate = 1;
  bool _playing = false;
  double _duration = 0;
  int _frame = 0;

  bool get playing => _playing;
  double get rate => _rate;
  double get duration => _duration;
  int get frame => _frame;

  /// 当前播放位置（秒）。播放中按真实时间 * 倍速插值。
  double get position {
    if (!_playing) return _anchorPosition;
    final elapsed = (_nowMicros() - _anchorMicros) / 1000000.0;
    if (elapsed <= 0) return _anchorPosition;
    final next = _anchorPosition + elapsed * _rate;
    if (_duration > 0 && next > _duration) return _duration;
    return next;
  }

  /// 原生时间事件校准：保持播放状态，只重设锚点。
  void syncPosition(double position, {double? duration}) {
    final safe = position.isFinite && position > 0 ? position : 0.0;
    _anchorPosition = safe;
    _anchorMicros = _nowMicros();
    if (duration != null && duration.isFinite && duration > 0) {
      _duration = duration;
    }
    notifyListeners();
  }

  /// 本地立即定位（拖动进度条/点歌词跳转），不等原生回调，交互不卡顿。
  void seekTo(double position) {
    final safe = position.isFinite && position > 0 ? position : 0.0;
    _anchorPosition = _duration > 0 && safe > _duration ? _duration : safe;
    _anchorMicros = _nowMicros();
    notifyListeners();
  }

  void setPlaying(bool playing) {
    if (_playing == playing) return;
    // 切换状态前先把当前插值位置固化，避免回跳。
    final current = position;
    _anchorPosition = current;
    _anchorMicros = _nowMicros();
    _playing = playing;
    notifyListeners();
  }

  void setRate(double rate) {
    if (!rate.isFinite || rate <= 0) return;
    final current = position;
    _anchorPosition = current;
    _anchorMicros = _nowMicros();
    _rate = rate;
    notifyListeners();
  }

  void setDuration(double duration) {
    if (duration.isFinite && duration > 0) _duration = duration;
  }

  void reset({double position = 0}) {
    _anchorPosition = position;
    _anchorMicros = _nowMicros();
    _playing = false;
    _duration = 0;
    notifyListeners();
  }

  /// 由播放页的 Ticker 每帧调用，通知自绘监听者重绘。
  void notifyFrame() {
    _frame++;
    notifyListeners();
  }
}
