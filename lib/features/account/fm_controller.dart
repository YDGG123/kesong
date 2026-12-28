import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/diagnostics/kesong_log.dart';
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
const String _fmSessionKey = 'kesong.fm.session.v1';
const String _fmOptionsCachePrefix = 'kesong.fm.options.v1.';

/// 冷启动续播时需要恢复的电台上下文：账号来源 + 频道 + 选项。
@immutable
class _SavedFmSession {
  const _SavedFmSession({
    required this.sourceId,
    required this.mode,
    required this.optionId,
  });

  final String sourceId;
  final FmMode mode;
  final String optionId;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'sourceId': sourceId,
      'mode': <String, Object?>{
        'id': mode.id,
        'label': mode.label,
        'hint': mode.hint,
        'group': mode.group,
        'personal': mode.personal,
      },
      'optionId': optionId,
      'savedAt': DateTime.now().millisecondsSinceEpoch,
    };
  }

  static _SavedFmSession? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final sourceId = raw['sourceId'];
    final modeMap = raw['mode'];
    if (sourceId is! String || sourceId.trim().isEmpty || modeMap is! Map) {
      return null;
    }
    final id = modeMap['id'];
    if (id is! String || id.trim().isEmpty) return null;
    final label = modeMap['label'];
    final hint = modeMap['hint'];
    final group = modeMap['group'];
    final personal = modeMap['personal'];
    final optionId = raw['optionId'];
    return _SavedFmSession(
      sourceId: sourceId,
      mode: FmMode(
        id: id,
        label: label is String && label.trim().isNotEmpty ? label : id,
        hint: hint is String ? hint : '',
        group: group == 'official' ? 'official' : 'you',
        personal: personal == true,
      ),
      optionId: optionId is String ? optionId : '',
    );
  }
}

/// 私人漫游「不喜欢」场景反馈的结果：是否发出垃圾桶反馈、是否成功、返回多少首。
@immutable
class FmDislikeOutcome {
  const FmDislikeOutcome({
    this.feedbackSent = false,
    this.feedbackOk = false,
    this.returned = 0,
  });

  /// 是否真的向插件发出了 `action=garbage` 垃圾桶反馈。
  final bool feedbackSent;

  /// 垃圾桶反馈是否成功（未发出时为 false）。
  final bool feedbackOk;

  /// 垃圾桶反馈返回了几首新歌。
  final int returned;
}

class _FmReportResult {
  const _FmReportResult({required this.ok, this.returned = 0, this.error});

  final bool ok;
  final int returned;
  final String? error;
}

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
///
/// 换台/模式切换只是选频道，不偷偷开播；只有 [start] 才真正开始播放。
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
  _SavedFmSession? _savedSession;
  bool _sessionRestoreHandled = false;
  bool _attachingRestoredSession = false;
  String _optionsModeId = '';
  int _optionsGeneration = 0;
  final Map<String, PluginFmOptionCatalog> _optionsCacheMemory =
      <String, PluginFmOptionCatalog>{};
  bool _lastTracksFetchFailed = false;
  int _lastResumeRetryAt = 0;

  /// 可选项目录首次失败后的静默重试间隔，测试可调短。
  @visibleForTesting
  Duration optionsRetryDelay = const Duration(milliseconds: 400);

  /// 曲目首次拉取失败后的静默重试间隔，测试可调短。
  @visibleForTesting
  Duration tracksRetryDelay = const Duration(milliseconds: 400);

  /// 回到前台时自动补拉失败请求的最小间隔，避免频繁切前后台刷接口。
  @visibleForTesting
  Duration resumeRetryThrottle = const Duration(seconds: 30);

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
      activeAccountProvider.select(
        (active) => (active.sourceId, active.pluginReady),
      ),
      (previous, next) {
        if (previous == null) return;
        if (previous.$1 != next.$1) {
          if (state.active) stop();
          _generation += 1;
          _optionsGeneration += 1;
          _optionsModeId = '';
          _optionsCacheMemory.clear();
          _lastTracksFetchFailed = false;
          _pending.clear();
          state = next.$1 == kCloudAccountSourceId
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
          _maybeRestoreSession();
          return;
        }
        // 冷启动首帧插件还没跑起来时 activeAccount 只是默认过渡态：
        // 同来源从「未就绪」变「就绪」也要再试一次恢复。
        if (!previous.$2 && next.$2) _maybeRestoreSession();
      },
    );
    ref.listen(pluginCloudRecommendationsActiveProvider, (previous, next) {
      if (!next || !state.active) return;
      // 插件账号刚恢复完成时，如果冷启动时首轮补歌或听歌模式/场景目录因插件未就绪
      // 被跳过，这里各补一次。
      final sourceId = ref.read(activeAccountProvider).sourceId;
      if (sourceId != kCloudAccountSourceId &&
          !state.hasOptions &&
          !state.optionsLoading &&
          state.optionsError == null &&
          _optionsModeId != state.mode.id) {
        unawaited(_loadOptionsIfNeeded(state.mode));
      }
      unawaited(_refill());
    });
    ref.listen(
      playerControllerProvider.select(
        (s) => (s.track?.id, s.index, s.queue.length, s.queueOrigin, s.status),
      ),
      (previous, next) {
        _maybeRestoreSession();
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
        } else if (current != null &&
            next.$4 == 'fm' &&
            previous != null &&
            previous.$5 == PlaybackStatus.idle &&
            next.$5 == PlaybackStatus.loading) {
          // 冷启动恢复后用户点继续播放：若恢复时队列已临近末尾且首轮补歌没成功，
          // 进入 loading 时插件通常已就绪，再补一次。
          final remaining = next.$3 - next.$2 - 1;
          if (remaining <= 3) unawaited(_refill());
        } else if (next.$4 == 'fm' &&
            previous != null &&
            previous.$5 == PlaybackStatus.playing &&
            next.$5 == PlaybackStatus.paused) {
          // 队列最后一首自然播完会停在 paused（如网易云私人漫游一次只给一首）；
          // 交给续播逻辑补下一首并接着播。
          unawaited(_continueAfterTrackEnded());
        }
      },
    );
    return const FmState();
  }

  /// 冷启动恢复的电台会话：只有当播放器恢复出的队列来源也是 fm、且当前账号
  /// 与保存时的来源一致时，才接管为进行中的私人 FM / 猜你喜欢。
  void _maybeRestoreSession() {
    if (!ref.mounted ||
        _sessionRestoreHandled ||
        _attachingRestoredSession ||
        state.active) {
      if (state.active) _sessionRestoreHandled = true;
      return;
    }
    final saved = _savedSession;
    if (saved == null) return;
    final active = ref.read(activeAccountProvider);
    if (!active.pluginReady) return;
    final player = ref.read(playerControllerProvider);
    if (player.track == null || player.queueOrigin != 'fm') return;
    if (active.sourceId != saved.sourceId) return;
    _attachingRestoredSession = true;
    _sessionRestoreHandled = true;
    try {
      _reportTimer?.cancel();
      _reportTimer = null;
      _pendingReport = null;
      _pending.clear();
      _exclude.clear();
      _generation += 1;
      _lastTrack = player.track;
      _lastStartedAt = DateTime.now().millisecondsSinceEpoch;
      state = state.copyWith(
        active: true,
        mode: saved.mode,
        optionId: saved.optionId,
        loading: false,
        error: null,
        note: null,
        batches: 0,
        loaded: player.queue.length,
      );
      if (saved.sourceId != kCloudAccountSourceId) {
        unawaited(_loadOptionsIfNeeded(saved.mode));
      }
      unawaited(_refill());
    } finally {
      _attachingRestoredSession = false;
    }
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
    } catch (_) {
      // 忽略损坏的 FM 历史。
    }
    try {
      final savedMode = await store.getString(_fmModeKey);
      if (savedMode != null && savedMode.isNotEmpty && ref.mounted) {
        state = state.copyWith(mode: FmMode.fromId(savedMode));
      }
    } catch (_) {
      // 忽略损坏的频道记忆。
    }
    try {
      final rawSession = await store.getString(_fmSessionKey);
      if (rawSession != null && rawSession.isNotEmpty) {
        _savedSession = _SavedFmSession.fromJson(jsonDecode(rawSession));
      }
    } catch (_) {
      // 忽略损坏的续播上下文。
    }
    _seenLoaded = true;
    if (ref.mounted) _maybeRestoreSession();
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

  Future<void> _persistSession() async {
    final active = ref.read(activeAccountProvider);
    final saved = _SavedFmSession(
      sourceId: active.sourceId,
      mode: state.mode,
      optionId: state.optionId,
    );
    _savedSession = saved;
    try {
      await ref
          .read(keyValueStoreProvider)
          .setString(_fmSessionKey, jsonEncode(saved.toJson()));
    } catch (_) {
      // 记录失败不影响本次播放。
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
  ///
  /// 只切到该频道并预加载可选项目录（如 QQ 音乐猜你喜欢会默认选中默认项），
  /// 不再自动开播：统一等用户在页面上点「开始收听」或选一个玩法后再播。
  Future<void> openChannel(FmMode mode) async {
    if (state.mode.id != mode.id) {
      if (state.active) stop();
      _resetOptionsState(mode);
    }
    await _persistMode(mode);
    final hasOptions = await _loadOptionsIfNeeded(mode);
    KesongLog.instance.log(
      KesongLogLevel.info,
      'playback',
      'fm.channel.open',
      message: '进入电台频道：${mode.label}（等待用户点击开始收听）',
      fields: <String, Object?>{
        'mode': mode.id,
        'sourceId': ref.read(activeAccountProvider).sourceId,
        'hasOptions': hasOptions,
        'active': state.active,
      },
    );
  }

  Future<bool> _loadOptionsIfNeeded(FmMode mode) async {
    if (!_pluginMode) return false;
    if (_optionsModeId == mode.id &&
        state.hasOptions &&
        state.optionsError == null) {
      return true;
    }
    final sourceId = ref.read(activeAccountProvider).sourceId;
    final gateway = ref.read(pluginCloudGatewayProvider);
    if (!gateway.supports(sourceId, 'recommendations@1', 'getFmOptions')) {
      return false;
    }

    var hasCached = state.hasOptions;
    if (!hasCached) {
      final cached = await _readCachedOptions(sourceId, mode.id);
      if (!ref.mounted) return false;
      if (cached != null && !cached.isEmpty) {
        final selectedId =
            cached.optionById(cached.selectedId)?.id ?? cached.firstOptionId;
        state = state.copyWith(
          options: cached,
          optionId: selectedId,
          optionsError: null,
        );
        hasCached = true;
      }
    }

    final generation = ++_optionsGeneration;
    _optionsModeId = mode.id;
    state = state.copyWith(
      optionsLoading: !state.hasOptions,
      optionsError: null,
    );

    Future<bool> doFetch() async {
      final catalog = await _requestOptionsWithRetry(
        gateway,
        sourceId,
        mode.id,
      );
      if (!ref.mounted || generation != _optionsGeneration) return false;
      if (catalog != null) {
        if (catalog.isEmpty) {
          // 请求成功但插件没有可选项目录：不算错误，按默认频道直接开播；
          // 冷启动恢复出来的 optionId 要保留，后续补歌仍按原风格请求。
          state = state.copyWith(
            options: const PluginFmOptionCatalog.empty(),
            optionsLoading: false,
            optionsError: null,
          );
          return false;
        }
        final currentId = state.optionId;
        final selectedId =
            catalog.optionById(currentId)?.id ??
            catalog.optionById(catalog.selectedId)?.id ??
            catalog.firstOptionId;
        state = state.copyWith(
          options: catalog,
          optionId: selectedId,
          optionsLoading: false,
          optionsError: null,
        );
        unawaited(_writeCachedOptions(sourceId, mode.id, catalog, selectedId));
        return true;
      }
      if (state.hasOptions) {
        state = state.copyWith(optionsLoading: false, optionsError: null);
        return true;
      }
      state = state.copyWith(
        options: const PluginFmOptionCatalog.empty(),
        optionsLoading: false,
        optionsError: '暂时没加载出来',
      );
      return false;
    }

    if (hasCached || state.hasOptions) {
      unawaited(doFetch());
      return true;
    }
    return doFetch();
  }

  Future<PluginFmOptionCatalog?> _requestOptionsWithRetry(
    PluginCloudGateway gateway,
    String sourceId,
    String channelId,
  ) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await gateway.getFmOptions(sourceId, channelId);
      } catch (_) {
        if (attempt == 0) {
          if (optionsRetryDelay > Duration.zero) {
            await Future<void>.delayed(optionsRetryDelay);
          }
          if (!ref.mounted) return null;
        }
      }
    }
    return null;
  }

  Future<PluginFmOptionCatalog?> _readCachedOptions(
    String sourceId,
    String channelId,
  ) async {
    final memKey = '$sourceId:$channelId';
    final memory = _optionsCacheMemory[memKey];
    if (memory != null) return memory;
    try {
      final raw = await ref
          .read(keyValueStoreProvider)
          .getString(_optionsCacheKey(sourceId, channelId));
      if (raw == null || raw.isEmpty) return null;
      final catalog = PluginFmOptionCatalog.fromJson(jsonDecode(raw));
      if (catalog != null && !catalog.isEmpty) {
        _optionsCacheMemory[memKey] = catalog;
        return catalog;
      }
    } catch (_) {
      // 损坏的缓存忽略。
    }
    return null;
  }

  String _optionsCacheKey(String sourceId, String channelId) =>
      '$_fmOptionsCachePrefix$sourceId.$channelId';

  Future<void> _writeCachedOptions(
    String sourceId,
    String channelId,
    PluginFmOptionCatalog catalog,
    String selectedId,
  ) async {
    final toStore = PluginFmOptionCatalog(
      groups: catalog.groups,
      selectedId: selectedId,
      subtitle: catalog.subtitle,
    );
    _optionsCacheMemory['$sourceId:$channelId'] = toStore;
    try {
      await ref
          .read(keyValueStoreProvider)
          .setString(
            _optionsCacheKey(sourceId, channelId),
            jsonEncode(toStore.toJson()),
          );
    } catch (_) {
      // 缓存写入失败不影响当前使用。
    }
  }

  /// 重新加载当前频道的可选项目录（加载失败后重试）。
  Future<void> reloadOptions() async {
    if (!_pluginMode) return;
    _optionsModeId = '';
    await _loadOptionsIfNeeded(state.mode);
  }

  /// 选中听歌模式/音乐风格：未开播时直接开播；已开播时按新选项重开一批。
  Future<void> selectOption(String optionId) async {
    final option = state.options.optionById(optionId);
    if (option == null) return;
    final changed = state.optionId != option.id;
    if (!changed && state.active) return;
    state = state.copyWith(optionId: option.id, optionsError: null);
    unawaited(
      _writeCachedOptions(
        ref.read(activeAccountProvider).sourceId,
        state.mode.id,
        state.options,
        option.id,
      ),
    );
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
    KesongLog.instance.log(
      KesongLogLevel.info,
      'playback',
      'fm.start',
      message: '开始播放电台：${state.mode.label}',
      fields: <String, Object?>{
        'mode': state.mode.id,
        'sourceId': ref.read(activeAccountProvider).sourceId,
        'optionId': state.optionId,
      },
    );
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
    _sessionRestoreHandled = true;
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
        await _persistSession();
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
    _sessionRestoreHandled = true;
    state = state.copyWith(active: false, loading: false);
    _pending.clear();
    _reportTimer?.cancel();
    _reportTimer = null;
    _pendingReport = null;
  }

  /// 切歌反馈先攒着：连续快切只在停下来的那首上发一次 action=play，
  /// 避免几秒内连续上报十几首触发酷狗风控。队列快放完需要补歌时会立刻冲刷。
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
      _reportChain = _reportChain.then((_) async {
        await _sendReport(pending);
      });
    }
    await _reportChain;
  }

  /// 把一次反馈排进串行链并拿到这次反馈的结果，供「不喜欢」提示文案区分成败。
  Future<_FmReportResult> _enqueueReport(_PendingFmReport report) {
    final completer = Completer<_FmReportResult>();
    _reportChain = _reportChain.then((_) async {
      _FmReportResult result;
      try {
        result = await _sendReport(report);
      } catch (error) {
        result = _FmReportResult(ok: false, error: '$error');
      }
      if (!completer.isCompleted) completer.complete(result);
    });
    return completer.future;
  }

  Future<_FmReportResult> _sendReport(_PendingFmReport report) async {
    final action = report.garbage ? 'garbage' : 'play';
    if (report.generation != _generation) {
      return _logReportFailure(report, action, 'stale', '会话已切换，丢弃这次的反馈');
    }
    if (!_pluginMode) {
      return _logReportFailure(report, action, 'plugin-offline', '账号插件还没就绪');
    }
    try {
      final currentSource = ref.read(activeAccountProvider).sourceId;
      if (report.sourceId != currentSource) {
        return _logReportFailure(report, action, 'source-changed', '账号来源已切换');
      }
      final tracks = await ref
          .read(pluginCloudGatewayProvider)
          .reportFmFeedback(
            report.sourceId,
            report.track,
            PluginFmFeedback(
              action: action,
              playtime: report.playtime,
              overplay: report.overplay,
              remain: report.remain,
              mode: report.mode,
              optionId: report.optionId,
              garbage: report.garbage,
            ),
          );
      final fresh = ref.mounted && report.generation == _generation;
      if (fresh) {
        _pending.addAll(tracks);
        if (state.active) state = state.copyWith(batches: state.batches + 1);
      }
      if (report.garbage) {
        KesongLog.instance.log(
          fresh ? KesongLogLevel.info : KesongLogLevel.warn,
          'playback',
          'fm.feedback',
          message: fresh
              ? '私人漫游垃圾桶反馈成功，返回 ${tracks.length} 首新歌'
              : '私人漫游垃圾桶反馈返回时会话已切换，丢弃返回结果',
          fields: <String, Object?>{
            'action': action,
            'ref': report.track.ref,
            'mode': report.mode,
            'ok': fresh,
            'returned': fresh ? tracks.length : 0,
          },
        );
      }
      if (!fresh) {
        return const _FmReportResult(ok: false, error: 'stale');
      }
      return _FmReportResult(ok: true, returned: tracks.length);
    } catch (error) {
      return _logReportFailure(report, action, '$error', '$error');
    }
  }

  _FmReportResult _logReportFailure(
    _PendingFmReport report,
    String action,
    Object? code,
    String detail,
  ) {
    KesongLog.instance.log(
      KesongLogLevel.warn,
      'playback',
      'fm.feedback',
      message: report.garbage ? '私人漫游垃圾桶反馈失败：$detail' : '私人漫游切歌反馈失败：$detail',
      fields: <String, Object?>{
        'action': action,
        'ref': report.track.ref,
        'mode': report.mode,
        'ok': false,
        'returned': 0,
        'error': '$code',
      },
    );
    return _FmReportResult(ok: false, error: '$code');
  }

  Future<List<Track>> _fetchBatch(int size, {bool forceFetch = false}) async {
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
          // 个人电台通常靠播放反馈续歌；队列放完续播时允许直接向插件要下一批。
          if (state.mode.isPersonal &&
              state.batches > 0 &&
              (!forceFetch || out.isNotEmpty)) {
            tracks = const <Track>[];
          } else {
            final sourceId = ref.read(activeAccountProvider).sourceId;
            tracks = await _fetchPluginTracksWithRetry(
              ref.read(pluginCloudGatewayProvider),
              sourceId,
              state.mode.id,
              state.optionId,
            );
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
          } else if (tracks.isNotEmpty) {
            _lastTracksFetchFailed = false;
          }
        } catch (error) {
          if (!ref.mounted) return const <Track>[];
          _lastTracksFetchFailed = true;
          if (state.active) {
            state = state.copyWith(note: '官方推荐这次没响应，点「换一批」或稍后再试');
          } else {
            state = state.copyWith(note: '推荐歌曲暂时没连上，切回前台会自动重试，也可稍后再点');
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

  Future<List<Track>> _fetchPluginTracksWithRetry(
    PluginCloudGateway gateway,
    String sourceId,
    String channelId,
    String optionId,
  ) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final page = await gateway.getFmTracks(
          sourceId,
          channelId,
          optionId: optionId,
        );
        _lastTracksFetchFailed = false;
        return page.tracks;
      } catch (_) {
        if (attempt == 0) {
          if (tracksRetryDelay > Duration.zero) {
            await Future<void>.delayed(tracksRetryDelay);
          }
          if (!ref.mounted) {
            throw StateError('fm controller disposed');
          }
          continue;
        }
        rethrow;
      }
    }
    return const <Track>[];
  }

  /// App 回到前台：若刚才因切后台或网络波动导致目录/曲目拉取失败，自动静默补拉一次。
  Future<void> onAppResumed() async {
    if (!ref.mounted || !_pluginMode) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastResumeRetryAt < resumeRetryThrottle.inMilliseconds) return;
    _lastResumeRetryAt = now;

    if (state.optionsError != null && !state.hasOptions) {
      unawaited(reloadOptions());
    }
    if (_lastTracksFetchFailed) {
      _lastTracksFetchFailed = false;
      if (state.active) {
        await _refill();
      } else if (state.error != null) {
        await start();
      }
    }
  }

  Future<void> _refill({bool forceFetch = false}) async {
    if (!state.active || _pulling) return;
    final player = ref.read(playerControllerProvider);
    if (player.queueOrigin != 'fm') return;
    if (player.queue.length - player.index > 4) return;
    if (!_pluginMode) {
      // 冷启动账号插件可能晚一步就绪，记下来等插件恢复/回前台时重试。
      _lastTracksFetchFailed = true;
      return;
    }
    final tracks = await _fetchBatch(20, forceFetch: forceFetch);
    if (!ref.mounted || tracks.isEmpty) return;
    ref.read(playerControllerProvider.notifier).appendToQueue(tracks);
    state = state.copyWith(loaded: state.loaded + tracks.length);
  }

  /// 电台 queue 放完后的续播：有些来源（网易云私人漫游）一次只返回一首，
  /// 播到最后没有下一首可切时播放器停在结尾，这里补一首并接着播。
  Future<void> _continueAfterTrackEnded() async {
    if (!ref.mounted || !state.active || _starting || _pulling) return;
    // 等播放器完成收尾（此时会把进度落到结尾），再区分是播完还是用户手动暂停。
    await Future<void>.delayed(Duration.zero);
    if (!ref.mounted || !state.active || _starting || _pulling) return;
    final player = ref.read(playerControllerProvider);
    if (player.queueOrigin != 'fm' || player.status != PlaybackStatus.paused) {
      return;
    }
    final current = player.track;
    if (current == null) return;
    if (player.index != player.queue.length - 1) return;
    final duration = player.duration;
    if (duration <= 0) return;
    final position = ref.read(playbackClockProvider).position;
    if (position < duration - 1.5) return;
    KesongLog.instance.log(
      KesongLogLevel.info,
      'playback',
      'fm.continue',
      message: '电台播完最后一首，自动补下一首',
      fields: <String, Object?>{
        'mode': state.mode.id,
        'ref': current.ref,
        'queueLength': player.queue.length,
      },
    );
    if (state.mode.isPersonal) {
      // 个人电台的下一首通常由播放反馈返回；先补发这次「播完」的上报。
      _reportTimer?.cancel();
      _reportTimer = null;
      _pendingReport = null;
      final report = _PendingFmReport(
        track: current,
        sourceId: ref.read(activeAccountProvider).sourceId,
        playtime: max(
          0,
          ((DateTime.now().millisecondsSinceEpoch - _lastStartedAt) / 1000)
              .round(),
        ),
        overplay: true,
        remain: 0,
        mode: state.mode.id,
        optionId: state.optionId,
        generation: _generation,
      );
      try {
        await _reportChain;
      } catch (_) {
        // 之前的上报失败不影响续播。
      }
      if (!ref.mounted || !state.active) return;
      await _sendReport(report);
      if (!ref.mounted || !state.active) return;
    }
    final before = ref.read(playerControllerProvider).queue.length;
    await _refill(forceFetch: true);
    if (!ref.mounted || !state.active) return;
    final updated = ref.read(playerControllerProvider);
    if (updated.queueOrigin != 'fm' || updated.queue.length <= before) {
      return;
    }
    // 接下来 listener 会把上一首当切歌再上报一次，这里跳过避免重复。
    _skipPlayReportFor = current.id;
    await ref.read(playerControllerProvider.notifier).playAt(before);
  }

  /// 用户把一首歌标成「不喜欢」时由不喜欢流程调用。
  ///
  /// - 正在私人 FM 里播这首：个人频道发官方 `action=garbage` 反馈（替代切歌的 play 上报），
  ///   把这首记进去重/exclude，防止官方再推；
  /// - 把还没播的同款曲从待补队列与播放队列清掉；正在播就切下一首；
  /// - 队列里没有下一首时（网易云私人漫游常一次只给一首）用垃圾桶反馈返回的新歌
  ///   （或重新拉一批）接上并立刻切过去，不让已标不喜欢的歌继续播。
  ///
  /// 返回垃圾桶反馈是否成功，供「不喜欢」提示文案区分成功与失败。
  Future<FmDislikeOutcome> onTrackDisliked(Track track) async {
    final player = ref.read(playerControllerProvider);
    final current = player.track;
    final isCurrent = current != null && sameTrack(current, track);
    _pending.removeWhere((item) => sameTrack(item, track));
    var feedbackSent = false;
    Future<_FmReportResult>? feedbackFuture;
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
        feedbackSent = true;
        feedbackFuture = _enqueueReport(garbage);
        KesongLog.instance.log(
          KesongLogLevel.info,
          'playback',
          'fm.dislike',
          message: '私人漫游不喜欢：提交垃圾桶反馈并切歌',
          fields: <String, Object?>{
            'mode': state.mode.id,
            'ref': track.ref,
            'playtime': playtime,
            'remain': remain,
          },
        );
      }
    }
    await ref.read(playerControllerProvider.notifier).dismissTrack(track);
    var feedbackOk = true;
    var returned = 0;
    if (feedbackFuture != null) {
      final result = await feedbackFuture;
      feedbackOk = result.ok;
      returned = result.returned;
    }
    if (!ref.mounted) {
      return FmDislikeOutcome(
        feedbackSent: feedbackSent,
        feedbackOk: feedbackOk,
        returned: returned,
      );
    }
    final after = ref.read(playerControllerProvider);
    final stillCurrent = after.track != null && sameTrack(after.track!, track);
    if (stillCurrent && state.active && after.queueOrigin == 'fm') {
      await _switchToNextAfterDislike(track);
    }
    return FmDislikeOutcome(
      feedbackSent: feedbackSent,
      feedbackOk: feedbackOk,
      returned: returned,
    );
  }

  /// 队列里已经没有下一首可切时，用垃圾桶返回的新歌（或重新拉一批）接上立即切歌。
  Future<void> _switchToNextAfterDislike(Track track) async {
    if (!ref.mounted || !state.active) return;
    await _flushReport();
    if (!ref.mounted || !state.active) return;
    await _refill(forceFetch: true);
    if (!ref.mounted || !state.active) return;
    final player = ref.read(playerControllerProvider);
    if (player.queueOrigin != 'fm') return;
    final current = player.track;
    if (current == null || !sameTrack(current, track)) return;
    var nextIndex = -1;
    for (var i = 0; i < player.queue.length; i++) {
      if (!sameTrack(player.queue[i], track)) {
        nextIndex = i;
        break;
      }
    }
    if (nextIndex < 0) return;
    // 接下来 listener 会把上一首当切歌再上报一次，这里跳过避免重复。
    _skipPlayReportFor = track.id;
    final notifier = ref.read(playerControllerProvider.notifier);
    await notifier.playAt(nextIndex);
    if (!ref.mounted) return;
    // 切走后再把这首已标不喜欢的歌从队列里清掉，避免「上一首」又切回它。
    await notifier.dismissTrack(track);
  }
}
