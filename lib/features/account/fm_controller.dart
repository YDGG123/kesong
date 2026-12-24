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
import '../plugins/auth/plugin_account_manager.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
import 'plugin_account_cloud.dart';
import 'active_account.dart';

@immutable
class FmMode {
  const FmMode({
    required this.id,
    required this.label,
    required this.hint,
    required this.group,
    this.personal = false,
  });

  final String id;
  final String label;
  final String hint;

  /// `you`（个性化）或 `official`（官方榜单，酷狗专用）。
  final String group;
  final bool personal;

  bool get isPersonal => personal;

  static const normal = FmMode(
    id: 'normal',
    label: '智能红心',
    hint: '按收藏与听完的歌来推',
    group: 'you',
    personal: true,
  );
  static const small = FmMode(
    id: 'small',
    label: '小众',
    hint: '避开大盘热歌，专挖冷门',
    group: 'you',
    personal: true,
  );
  static const classic = FmMode(
    id: 'classic',
    label: '经典',
    hint: '官方经典怀旧榜',
    group: 'official',
  );
  static const hot = FmMode(
    id: 'hot',
    label: '热门',
    hint: '官方热门榜，跟着大盘走',
    group: 'official',
  );
  static const vip = FmMode(
    id: 'vip',
    label: 'VIP',
    hint: '官方会员专属频道',
    group: 'official',
  );

  static const values = <FmMode>[normal, small, classic, hot, vip];

  static FmMode fromId(String? id) {
    return values.firstWhere((mode) => mode.id == id, orElse: () => normal);
  }

  static FmMode fromPluginEntry(PluginRecommendationEntry entry) {
    final hint = entry.hint.trim();
    return FmMode(
      id: entry.id,
      label: entry.name,
      hint: hint.isNotEmpty ? hint : '为你连续推荐',
      group: 'you',
      personal: entry.personal,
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
    this.options = const PluginFmOptionCatalog.empty(),
    this.optionId = '',
    this.optionsLoading = false,
    this.optionsError,
  });

  final bool active;
  final FmMode mode;
  final bool loading;
  final String? error;
  final String? note;
  final int batches;
  final int loaded;

  /// 当前频道的可选项目录（如 QQ 音乐猜你的听歌模式/音乐风格）。
  final PluginFmOptionCatalog options;
  final String optionId;
  final bool optionsLoading;
  final String? optionsError;

  PluginFmOption? get selectedOption => options.optionById(optionId);

  bool get hasOptions => !options.isEmpty;

  FmState copyWith({
    bool? active,
    FmMode? mode,
    bool? loading,
    Object? error = _unset,
    Object? note = _unset,
    int? batches,
    int? loaded,
    PluginFmOptionCatalog? options,
    String? optionId,
    bool? optionsLoading,
    Object? optionsError = _unset,
  }) {
    return FmState(
      active: active ?? this.active,
      mode: mode ?? this.mode,
      loading: loading ?? this.loading,
      error: identical(error, _unset) ? this.error : error as String?,
      note: identical(note, _unset) ? this.note : note as String?,
      batches: batches ?? this.batches,
      loaded: loaded ?? this.loaded,
      options: options ?? this.options,
      optionId: optionId ?? this.optionId,
      optionsLoading: optionsLoading ?? this.optionsLoading,
      optionsError: identical(optionsError, _unset)
          ? this.optionsError
          : optionsError as String?,
    );
  }
}

const Object _unset = Object();

const String _fmSeenKey = 'kesong.fm.seen.v1';
const String _fmModeKey = 'kesong.fm.mode.v1';

class _PendingFmReport {
  const _PendingFmReport({
    required this.track,
    required this.sourceId,
    required this.playtime,
    required this.overplay,
    required this.remain,
    required this.mode,
    required this.optionId,
    required this.generation,
    this.garbage = false,
  });

  final Track track;
  final String sourceId;
  final int playtime;
  final bool overplay;
  final int remain;
  final String mode;
  final String optionId;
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
  String _optionsModeId = '';
  int _optionsGeneration = 0;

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
    ref.listen(activeAccountProvider.select((active) => active.sourceId), (
      previous,
      next,
    ) {
      if (previous == null || previous == next) return;
      if (state.active) stop();
      _generation += 1;
      _optionsGeneration += 1;
      _optionsModeId = '';
      _pending.clear();
      state = next == kCloudAccountSourceId
          ? state.copyWith(
              mode: FmMode.normal,
              error: null,
              note: null,
              batches: 0,
              loaded: 0,
              options: const PluginFmOptionCatalog.empty(),
              optionId: '',
              optionsLoading: false,
              optionsError: null,
            )
          : const FmState();
    });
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

  Future<void> _persistMode(FmMode mode) async {
    final active = ref.read(activeAccountProvider);
    if (active.sourceId == kCloudAccountSourceId) {
      try {
        await ref.read(keyValueStoreProvider).setString(_fmModeKey, mode.id);
      } catch (_) {
        // 忽略。
      }
    }
  }

  void _resetOptionsState(FmMode mode) {
    _optionsGeneration += 1;
    _optionsModeId = '';
    state = state.copyWith(
      mode: mode,
      options: const PluginFmOptionCatalog.empty(),
      optionId: '',
      optionsLoading: false,
      optionsError: null,
    );
  }

  /// 只切换频道，不开始播放。
  Future<void> selectMode(FmMode mode) async {
    if (state.mode.id != mode.id) _resetOptionsState(mode);
    await _persistMode(mode);
    if (state.active) await start();
  }

  /// 从发现页的独立入口卡片进入频道。
  Future<void> openChannel(FmMode mode) async {
    final sameActive = state.active && state.mode.id == mode.id;
    if (state.mode.id != mode.id) {
      if (state.active) stop();
      _resetOptionsState(mode);
    }
    await _persistMode(mode);
    if (sameActive) {
      await _loadOptionsIfNeeded(mode);
      return;
    }
    final hasOptions = await _loadOptionsIfNeeded(mode);
    if (!hasOptions) await start();
  }

  Future<bool> _loadOptionsIfNeeded(FmMode mode) async {
    if (!_pluginMode) return false;
    if (_optionsModeId == mode.id && state.hasOptions) return true;
    final sourceId = ref.read(activeAccountProvider).sourceId;
    final gateway = ref.read(pluginCloudGatewayProvider);
    if (!gateway.supports(sourceId, 'recommendations@1', 'getFmOptions')) {
      return false;
    }
    final generation = ++_optionsGeneration;
    _optionsModeId = mode.id;
    state = state.copyWith(
      options: const PluginFmOptionCatalog.empty(),
      optionId: '',
      optionsLoading: true,
      optionsError: null,
    );
    try {
      final catalog = await gateway.getFmOptions(sourceId, mode.id);
      if (!ref.mounted || generation != _optionsGeneration) return false;
      if (catalog.isEmpty) {
        state = state.copyWith(
          options: const PluginFmOptionCatalog.empty(),
          optionId: '',
          optionsLoading: false,
        );
        return false;
      }
      final selectedId =
          catalog.optionById(catalog.selectedId)?.id ?? catalog.firstOptionId;
      state = state.copyWith(
        options: catalog,
        optionId: selectedId,
        optionsLoading: false,
        optionsError: null,
      );
      return true;
    } catch (error) {
      if (!ref.mounted || generation != _optionsGeneration) return false;
      state = state.copyWith(
        options: const PluginFmOptionCatalog.empty(),
        optionId: '',
        optionsLoading: false,
        optionsError: _short(error),
      );
      return false;
    }
  }

  /// 重新加载当前频道的可选项目录（加载失败后重试）。
  Future<void> reloadOptions() async {
    if (!_pluginMode) return;
    _optionsModeId = '';
    final hasOptions = await _loadOptionsIfNeeded(state.mode);
    if (!hasOptions && !state.active) await start();
  }

  /// 选中听歌模式/音乐风格：未开播时直接开播；已开播时按新选项重开一批。
  Future<void> selectOption(String optionId) async {
    final option = state.options.optionById(optionId);
    if (option == null) return;
    final changed = state.optionId != option.id;
    if (!changed && state.active) return;
    state = state.copyWith(optionId: option.id, optionsError: null);
    await start();
  }

  /// 开播当前频道（换台/重开都走这里）。
  bool get _pluginMode =>
      ref.read(pluginCloudRecommendationsActiveProvider) &&
      _pluginUserId().isNotEmpty;

  String _pluginUserId() {
    final sourceId = ref.read(activeAccountProvider).sourceId;
    return ref.read(pluginAccountManagerProvider).accounts[sourceId]?.userId ??
        '';
  }

  Future<void> start() async {
    if (!_pluginMode) {
      final active = ref.read(activeAccountProvider);
      final loggedIn = active.pluginReady && active.state.isLoggedIn;
      final label = active.pluginReady ? active.sourceName : '酷狗';
      state = state.copyWith(
        active: false,
        loading: false,
        error: loggedIn
            ? '当前${active.sourceName}账号暂不支持私人电台，请切换账号或更新账号插件'
            : '登录$label账号后才能使用私人电台',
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
      // 开播时队列替换会先让旧的 state.track 短暂对上新的 index，
      // 这段过渡不能当成切歌去回传上一首。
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

  /// 切歌反馈先攒着：连续快切只在停下来的那首上发一次 action=play，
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
      sourceId: ref.read(activeAccountProvider).sourceId,
      playtime: playtime,
      overplay: overplay,
      remain: remain,
      mode: state.mode.id,
      optionId: state.optionId,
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
    if (!_pluginMode) return;
    try {
      final currentSource = ref.read(activeAccountProvider).sourceId;
      if (report.sourceId != currentSource) return;
      final tracks = await ref
          .read(pluginCloudGatewayProvider)
          .reportFmFeedback(
            report.sourceId,
            report.track,
            PluginFmFeedback(
              action: report.garbage ? 'garbage' : 'play',
              playtime: report.playtime,
              overplay: report.overplay,
              remain: report.remain,
              mode: report.mode,
              optionId: report.optionId,
              garbage: report.garbage,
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
      final pluginMode = _pluginMode;
      final out = <Track>[];
      if (state.mode.isPersonal) {
        await _flushReport();
        if (!ref.mounted) return const <Track>[];
        out.addAll(_pending);
        _pending.clear();
      }
      var requested = false;
      if (pluginMode && out.length < size) {
        try {
          final List<Track> tracks;
          if (state.mode.isPersonal && state.batches > 0) {
            tracks = const <Track>[];
          } else {
            final sourceId = ref.read(activeAccountProvider).sourceId;
            tracks =
                (await ref
                        .read(pluginCloudGatewayProvider)
                        .getFmTracks(
                          sourceId,
                          state.mode.id,
                          optionId: state.optionId,
                        ))
                    .tracks;
          }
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
          sourceId: ref.read(activeAccountProvider).sourceId,
          playtime: playtime,
          overplay: false,
          remain: remain,
          mode: state.mode.id,
          optionId: state.optionId,
          generation: _generation,
          garbage: true,
        );
        _reportChain = _reportChain.then((_) => _sendReport(garbage));
      }
    }
    await ref.read(playerControllerProvider.notifier).dismissTrack(track);
  }
}
