import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/data/prefs.dart';
import '../player/dislike_controller.dart';
import '../player/models/song_match.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import 'account_controller.dart';

enum FmMode {
  normal('normal', '智能红心', '按收藏与听完的歌来推', 'you'),
  small('small', '小众', '避开大盘热歌，专挖冷门', 'you'),
  classic('classic', '经典', '官方经典怀旧榜', 'official', cardId: 2),
  hot('hot', '热门', '官方热门榜，跟着大盘走', 'official', cardId: 3),
  vip('vip', 'VIP', '官方会员专属频道', 'official', cardId: 6);

  const FmMode(this.id, this.label, this.hint, this.group, {this.cardId});

  final String id;
  final String label;
  final String hint;
  final String group;
  final int? cardId;

  bool get isPersonal => id == 'normal' || id == 'small';

  static FmMode fromId(String? id) {
    return FmMode.values.firstWhere(
      (mode) => mode.id == id,
      orElse: () => FmMode.normal,
    );
  }
}

@immutable
class FmState {
  const FmState({
    this.active = false,
    this.mode = FmMode.normal,
    this.loading = false,
    this.error,
    this.note,
    this.batches = 0,
    this.loaded = 0,
  });

  final bool active;
  final FmMode mode;
  final bool loading;
  final String? error;
  final String? note;
  final int batches;
  final int loaded;

  FmState copyWith({
    bool? active,
    FmMode? mode,
    bool? loading,
    Object? error = _unset,
    Object? note = _unset,
    int? batches,
    int? loaded,
  }) {
    return FmState(
      active: active ?? this.active,
      mode: mode ?? this.mode,
      loading: loading ?? this.loading,
      error: identical(error, _unset) ? this.error : error as String?,
      note: identical(note, _unset) ? this.note : note as String?,
      batches: batches ?? this.batches,
      loaded: loaded ?? this.loaded,
    );
  }
}

const Object _unset = Object();

const String _fmSeenKey = 'mo.fm.seen.v1';
const String _fmModeKey = 'mo.fm.mode.v1';

class _PendingFmReport {
  const _PendingFmReport({
    required this.track,
    required this.playtime,
    required this.overplay,
    required this.remain,
    required this.mode,
    required this.generation,
    this.garbage = false,
  });

  final Track track;
  final int playtime;
  final bool overplay;
  final int remain;
  final String mode;
  final int generation;

  /// true 表示「不喜欢」的官方反馈（action=garbage），不是普通切歌的 play 上报。
  final bool garbage;
}

final fmControllerProvider = NotifierProvider<FmController, FmState>(
  FmController.new,
);

/// 私人 FM：官方推荐 → 去重窗口 → 切歌回传 → 快放完自动补队列。
class FmController extends Notifier<FmState> {
  final Set<String> _seen = <String>{};
  final Set<String> _exclude = <String>{};
  final List<Track> _pending = <Track>[];
  bool _pulling = false;
  Future<void> _reportChain = Future<void>.value();
  Timer? _reportTimer;
  _PendingFmReport? _pendingReport;
  int _generation = 0;
  Track? _lastTrack;
  int _lastStartedAt = 0;
  bool _starting = false;
  bool _seenLoaded = false;
  Future<void>? _seenLoadFuture;

  /// 已发过 garbage（不喜欢）反馈的曲目 id：切歌时不再为它补发 play 上报。
  String? _skipPlayReportFor;

  /// 快速连续切歌时的上报合并窗口，测试可调短。
  @visibleForTesting
  Duration reportDebounce = const Duration(milliseconds: 2500);

  @override
  FmState build() {
    final store = ref.read(keyValueStoreProvider);
    _seenLoadFuture = _loadSeen(store);
    unawaited(_seenLoadFuture);
    ref.listen(
      playerControllerProvider.select(
        (s) => (s.track?.id, s.index, s.queue.length, s.queueOrigin),
      ),
      (previous, next) {
        if (!state.active || _starting) return;
        if (next.$4 != 'fm') {
          Future<void>.microtask(() {
            if (state.active) {
              state = state.copyWith(active: false);
              _pending.clear();
            }
          });
          return;
        }
        final player = ref.read(playerControllerProvider);
        final current = player.track;
        if (current != null && current.id != _lastTrack?.id) {
          final previousTrack = _lastTrack;
          if (previousTrack != null) {
            _scheduleReport(previousTrack);
          }
          _lastTrack = current;
          _lastStartedAt = DateTime.now().millisecondsSinceEpoch;
          // 只在真正切到新歌后补队列；index 改变但新歌还在加载时不提前拉。
          final remaining = next.$3 - next.$2 - 1;
          if (remaining <= 3) unawaited(_refill());
        }
      },
    );
    return const FmState();
  }

  Future<void> _loadSeen(KeyValueStore store) async {
    try {
      final raw = await store.getString(_fmSeenKey);
      if (raw != null && raw.isNotEmpty) {
        final parsed = jsonDecode(raw);
        if (parsed is List) {
          _seen.addAll(parsed.whereType<String>());
        }
      }
      final savedMode = await store.getString(_fmModeKey);
      if (savedMode != null && savedMode.isNotEmpty && ref.mounted) {
        state = state.copyWith(mode: FmMode.fromId(savedMode));
      }
    } catch (_) {
      // 忽略损坏的 FM 历史。
    }
    _seenLoaded = true;
  }

  Future<void> _persistSeen() async {
    try {
      await ref
          .read(keyValueStoreProvider)
          .setString(_fmSeenKey, jsonEncode(_seen.toList()));
    } catch (_) {
      // 忽略。
    }
  }

  void _markSeen(Track track) {
    final key = track.ref.toLowerCase();
    if (key.isEmpty) return;
    _seen.remove(key);
    _seen.add(key);
    if (_seen.length > 240) {
      final trimmed = _seen.toList().sublist(_seen.length - 240);
      _seen
        ..clear()
        ..addAll(trimmed);
    }
    _exclude.add(key);
  }

  /// 只切换频道，不开始播放。
  Future<void> selectMode(FmMode mode) async {
    state = state.copyWith(mode: mode);
    try {
      await ref.read(keyValueStoreProvider).setString(_fmModeKey, mode.id);
    } catch (_) {
      // 忽略。
    }
    if (state.active) await start();
  }

  /// 开播当前频道（换台/重开都走这里）。
  Future<void> start() async {
    final account = ref.read(accountControllerProvider);
    if (!account.isLoggedIn) {
      state = state.copyWith(
        active: false,
        loading: false,
        error: '登录酷狗账号后才能使用私人 FM',
      );
      return;
    }
    if (!_seenLoaded && _seenLoadFuture != null) {
      await _seenLoadFuture;
    }
    _pending.clear();
    _exclude.clear();
    _generation += 1;
    _reportTimer?.cancel();
    _reportTimer = null;
    _pendingReport = null;
    _lastTrack = null;
    state = state.copyWith(
      active: true,
      loading: true,
      error: null,
      note: null,
      batches: 0,
      loaded: 0,
    );
    try {
      final tracks = await _fetchBatch(30);
      if (!ref.mounted) return;
      if (tracks.isEmpty) {
        state = state.copyWith(
          loading: false,
          active: false,
          error: state.note ?? '私人 FM 这次没拿到歌，稍后再试',
        );
        return;
      }
      final player = ref.read(playerControllerProvider.notifier);
      state = state.copyWith(loading: false, loaded: tracks.length);
      // 开播时队列替换会先让旧的 state.track 短暂对上新的 index。
      _starting = true;
      try {
        await player.playTrack(
          tracks.first,
          queue: tracks,
          index: 0,
          origin: 'fm',
        );
        if (!ref.mounted) return;
        _lastTrack = ref.read(playerControllerProvider).track ?? tracks.first;
        _lastStartedAt = DateTime.now().millisecondsSinceEpoch;
      } finally {
        _starting = false;
      }
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(loading: false, active: false, error: '$error');
    }
  }

  /// 换一批：丢弃当前 FM 队列，重新领一批（不影响普通列表）。
  Future<void> nextStation() => start();

  void stop() {
    state = state.copyWith(active: false, loading: false);
    _pending.clear();
    _reportTimer?.cancel();
    _reportTimer = null;
    _pendingReport = null;
  }

  /// 切歌反馈先攒着：连续快切只在停下来的那首上发一次 action=play。
  void _scheduleReport(Track track) {
    if (_skipPlayReportFor == track.id) {
      _skipPlayReportFor = null;
      return;
    }
    if (!state.mode.isPersonal) return;
    final playtime = max(
      0,
      ((DateTime.now().millisecondsSinceEpoch - _lastStartedAt) / 1000).round(),
    );
    final overplay = playtime >= max(20, (track.duration ?? 0) * 0.75);
    final player = ref.read(playerControllerProvider);
    final remain = max(0, player.queue.length - player.index - 1);
    _pendingReport = _PendingFmReport(
      track: track,
      playtime: playtime,
      overplay: overplay,
      remain: remain,
      mode: state.mode.id,
      generation: _generation,
    );
    _reportTimer?.cancel();
    _reportTimer = Timer(reportDebounce, () {
      _reportTimer = null;
      unawaited(_flushReport());
    });
  }

  Future<void> _flushReport() async {
    _reportTimer?.cancel();
    _reportTimer = null;
    final pending = _pendingReport;
    _pendingReport = null;
    if (pending != null) {
      _reportChain = _reportChain.then((_) => _sendReport(pending));
    }
    await _reportChain;
  }

  Future<void> _sendReport(_PendingFmReport report) async {
    if (report.generation != _generation) return;
    final account = ref.read(accountControllerProvider);
    if (!account.isLoggedIn) return;
    try {
      final repository = ref.read(accountRepositoryProvider);
      final tracks = await repository.withAuth(
        (token, userid) => repository.api.fetchPersonalFm(
          token,
          userid,
          feedbackHash: report.track.ref,
          feedbackPlaytime: report.playtime.toDouble(),
          feedbackOverplay: report.overplay,
          feedbackGarbage: report.garbage,
          feedbackSongId: report.track.cloudAudioId,
          remain: report.remain,
          mode: report.mode,
        ),
      );
      if (!ref.mounted || report.generation != _generation) return;
      _pending.addAll(tracks);
      if (state.active) state = state.copyWith(batches: state.batches + 1);
    } catch (_) {
      // 回传失败不影响继续放。
    }
  }

  Future<List<Track>> _fetchBatch(int size) async {
    if (_pulling) return const <Track>[];
    _pulling = true;
    try {
      final account = ref.read(accountControllerProvider);
      final repository = ref.read(accountRepositoryProvider);
      final out = <Track>[];
      if (state.mode.isPersonal) {
        await _flushReport();
        if (!ref.mounted) return const <Track>[];
        out.addAll(_pending);
        _pending.clear();
      }
      var requested = false;
      if (account.isLoggedIn && out.length < size) {
        try {
          final tracks = state.mode.isPersonal
              ? (state.batches == 0
                    ? await repository.withAuth(
                        (token, userid) => repository.api.fetchPersonalFm(
                          token,
                          userid,
                          action: 'login',
                          mode: state.mode.id,
                        ),
                      )
                    : const <Track>[])
              : await repository.withAuth(
                  (token, userid) => repository.api.fetchStyleCard(
                    token,
                    userid,
                    state.mode.cardId ?? 2,
                  ),
                );
          if (!ref.mounted) return const <Track>[];
          if (tracks.isNotEmpty) requested = true;
          out.addAll(tracks);
          if (state.active) {
            state = state.copyWith(
              batches: state.batches + (requested ? 1 : 0),
              note: tracks.isEmpty && state.mode.isPersonal && state.batches > 0
                  ? '官方这次没补新歌，先放完队列里的歌'
                  : null,
            );
          }
        } catch (error) {
          if (!ref.mounted) return const <Track>[];
          if (state.active) {
            state = state.copyWith(note: '官方推荐没回（${_short(error)}）');
          }
        }
      }
      final queueIds = ref
          .read(playerControllerProvider)
          .queue
          .map((e) => e.id)
          .toSet();
      final dislike = ref.read(dislikeControllerProvider);
      final fresh = <Track>[];
      final seenKeys = <String>{};
      for (final track in out) {
        final key = track.ref.toLowerCase();
        if (key.isEmpty) continue;
        if (_seen.contains(key) || _exclude.contains(key)) continue;
        if (queueIds.contains(track.id)) continue;
        if (dislike.isDisliked(track)) continue;
        if (!seenKeys.add(key)) continue;
        fresh.add(track);
      }
      final result = fresh.take(size).toList();
      for (final track in result) {
        _markSeen(track);
      }
      if (result.isNotEmpty) unawaited(_persistSeen());
      return result;
    } finally {
      _pulling = false;
    }
  }

  String _short(Object error) {
    final text = '$error';
    return text.length > 36 ? '${text.substring(0, 36)}…' : text;
  }

  Future<void> _refill() async {
    if (!state.active || _pulling) return;
    final player = ref.read(playerControllerProvider);
    if (player.queueOrigin != 'fm') return;
    if (player.queue.length - player.index > 4) return;
    final tracks = await _fetchBatch(20);
    if (!ref.mounted || tracks.isEmpty) return;
    ref.read(playerControllerProvider.notifier).appendToQueue(tracks);
    state = state.copyWith(loaded: state.loaded + tracks.length);
  }

  /// 用户把一首歌标成「不喜欢」时由不喜欢流程调用。
  Future<void> onTrackDisliked(Track track) async {
    final player = ref.read(playerControllerProvider);
    final current = player.track;
    final isCurrent = current != null && sameTrack(current, track);
    _pending.removeWhere((item) => sameTrack(item, track));
    if (isCurrent && state.active && player.queueOrigin == 'fm') {
      _markSeen(track);
      unawaited(_persistSeen());
      if (state.mode.isPersonal) {
        if (_pendingReport != null && _pendingReport!.track.id == track.id) {
          _reportTimer?.cancel();
          _reportTimer = null;
          _pendingReport = null;
        }
        _skipPlayReportFor = track.id;
        final playtime = max(
          0,
          ((DateTime.now().millisecondsSinceEpoch - _lastStartedAt) / 1000)
              .round(),
        );
        final remain = max(0, player.queue.length - player.index - 1);
        final garbage = _PendingFmReport(
          track: track,
          playtime: playtime,
          overplay: false,
          remain: remain,
          mode: state.mode.id,
          generation: _generation,
          garbage: true,
        );
        _reportChain = _reportChain.then((_) => _sendReport(garbage));
      }
    }
    await ref.read(playerControllerProvider.notifier).dismissTrack(track);
  }
}
