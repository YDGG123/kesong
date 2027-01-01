import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/diagnostics/kesong_log.dart';
import '../../core/storage/key_value_store.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../update/update_config.dart'
    show kIsDevUpdateChannel, parseUpdateManifestUris;
import '../update/update_controller.dart'
    show
        kDevAutoUpdateInterval,
        kReleaseAutoUpdateInterval,
        updateBridgeProvider,
        updateCurrentVersionProvider;
import 'announcement_config.dart';
import 'announcement_models.dart';
import 'announcement_network.dart';

enum AnnouncementPhase { idle, loading, ready, error }

@immutable
class AnnouncementState {
  const AnnouncementState({
    this.phase = AnnouncementPhase.idle,
    this.items = const <Announcement>[],
    this.fetchedAt,
    this.fromCache = false,
    this.offline = false,
    this.error,
    this.readIds = const <String>{},
    this.dismissedBannerIds = const <String>{},
  });

  final AnnouncementPhase phase;

  /// 当前时间与当前版本可见的公告，按发布时间倒序。
  final List<Announcement> items;

  /// 当前列表来自哪一次成功拉取。
  final DateTime? fetchedAt;

  /// 当前列表是否直接来自本地缓存（冷启动还没刷新成功）。
  final bool fromCache;

  /// 已有缓存列表但最近一次刷新失败，界面顶部显示离线提示。
  final bool offline;

  final String? error;
  final Set<String> readIds;

  /// 用户点过顶部条 × 的公告 id：不再顶出顶部条，但仍算未读。
  final Set<String> dismissedBannerIds;

  bool get isInitialLoading =>
      phase == AnnouncementPhase.idle || phase == AnnouncementPhase.loading;

  bool get hasItems => items.isNotEmpty;

  List<Announcement> get unreadItems =>
      items.where((item) => !readIds.contains(item.id)).toList(growable: false);

  int get unreadCount =>
      items.where((item) => !readIds.contains(item.id)).length;

  bool get hasUnread => unreadCount > 0;

  bool isRead(String id) => readIds.contains(id);

  /// 「我的」页顶部重要公告条：最新一条未读、未被 × 忽略的重要公告。
  Announcement? get bannerItem {
    for (final item in items) {
      if (!item.isImportant) continue;
      if (readIds.contains(item.id)) continue;
      if (dismissedBannerIds.contains(item.id)) continue;
      return item;
    }
    return null;
  }

  AnnouncementState copyWith({
    AnnouncementPhase? phase,
    List<Announcement>? items,
    Object? fetchedAt = _unset,
    bool? fromCache,
    bool? offline,
    Object? error = _unset,
    Set<String>? readIds,
    Set<String>? dismissedBannerIds,
  }) {
    return AnnouncementState(
      phase: phase ?? this.phase,
      items: items ?? this.items,
      fetchedAt: identical(fetchedAt, _unset)
          ? this.fetchedAt
          : fetchedAt as DateTime?,
      fromCache: fromCache ?? this.fromCache,
      offline: offline ?? this.offline,
      error: identical(error, _unset) ? this.error : error as String?,
      readIds: readIds ?? this.readIds,
      dismissedBannerIds: dismissedBannerIds ?? this.dismissedBannerIds,
    );
  }
}

const Object _unset = Object();

final announcementNetworkProvider = Provider<AnnouncementNetwork>(
  (ref) => HttpAnnouncementNetwork(),
);

/// 公告清单地址列表：第一个是主地址，其余为回退地址。
final announcementUrisProvider = Provider<List<Uri>>((ref) {
  return parseUpdateManifestUris(kAnnouncementUrlsRaw);
});

final announcementClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 自动检查间隔：与更新一致，正式通道 12 小时；开发通道 30 分钟。
final announcementAutoCheckIntervalProvider = Provider<Duration>((ref) {
  return kIsDevUpdateChannel
      ? kDevAutoUpdateInterval
      : kReleaseAutoUpdateInterval;
});

/// 自动检查默认在真机/模拟器开启；Widget 测试默认关闭，自动检查用例显式覆盖。
final announcementAutoCheckEnabledProvider = Provider<bool>((ref) {
  return !KesongMascotMotion.isTestBinding;
});

final announcementControllerProvider =
    NotifierProvider<AnnouncementController, AnnouncementState>(
      AnnouncementController.new,
    );

class AnnouncementController extends Notifier<AnnouncementState> {
  AnnouncementMeta _meta = const AnnouncementMeta();
  bool _bootstrapped = false;
  Future<void>? _bootstrapFuture;
  Future<void>? _inFlight;

  @override
  AnnouncementState build() => const AnnouncementState();

  Future<AppVersion> _resolveCurrentVersion() async {
    try {
      return await ref.read(updateBridgeProvider).currentVersion();
    } catch (_) {
      return ref.read(updateCurrentVersionProvider);
    }
  }

  Future<AnnouncementMeta> _andLoadMeta() async {
    try {
      final raw = await ref
          .read(keyValueStoreProvider)
          .getString(kAnnouncementStateKey);
      return AnnouncementMeta.decode(raw);
    } catch (_) {
      return const AnnouncementMeta();
    }
  }

  Future<void> _writeMeta() async {
    if (!ref.mounted) return;
    try {
      await ref
          .read(keyValueStoreProvider)
          .setString(kAnnouncementStateKey, _meta.encode());
    } catch (_) {
      // 本地状态写不进去也不影响本次会话的已读展示。
    }
  }

  Future<void> _writeCache(String raw, DateTime fetchedAt) async {
    if (!ref.mounted) return;
    try {
      final cache = AnnouncementCache(raw: raw, fetchedAt: fetchedAt);
      await ref
          .read(keyValueStoreProvider)
          .setString(kAnnouncementCacheKey, cache.encode());
    } catch (_) {
      // 缓存失败下次打开当作无缓存处理。
    }
  }

  /// 读取本地已读/忽略状态与上次清单缓存；不发起网络请求。
  Future<void> bootstrap() {
    if (_bootstrapped) return Future<void>.value();
    final pending = _bootstrapFuture;
    if (pending != null) return pending;
    final future = _doBootstrap();
    _bootstrapFuture = future;
    return future.whenComplete(() {
      if (identical(_bootstrapFuture, future)) _bootstrapFuture = null;
    });
  }

  Future<void> _doBootstrap() async {
    final meta = await _andLoadMeta();
    String? cacheRaw;
    try {
      cacheRaw = await ref
          .read(keyValueStoreProvider)
          .getString(kAnnouncementCacheKey);
    } catch (_) {
      cacheRaw = null;
    }
    final now = ref.read(announcementClockProvider)();
    final current = await _resolveCurrentVersion();
    if (!ref.mounted) return;
    _meta = meta;
    List<Announcement> cachedItems = const <Announcement>[];
    DateTime? cachedAt;
    var hasCache = false;
    if (cacheRaw != null && cacheRaw.trim().isNotEmpty) {
      try {
        final cache = AnnouncementCache.decode(cacheRaw);
        final feed = parseAnnouncementFeed(cache.raw);
        cachedItems = activeAnnouncements(feed, now: now, current: current);
        cachedAt = cache.fetchedAt;
        hasCache = true;
      } catch (_) {
        hasCache = false;
      }
    }
    state = state.copyWith(
      phase: hasCache ? AnnouncementPhase.ready : AnnouncementPhase.idle,
      items: cachedItems,
      fetchedAt: cachedAt,
      fromCache: hasCache,
      offline: false,
      readIds: Set<String>.unmodifiable(_meta.read.keys),
      dismissedBannerIds: Set<String>.unmodifiable(_meta.dismissed.keys),
    );
    _bootstrapped = true;
  }

  /// 拉取公告清单：先主地址，失败后依次回退；失败时保留缓存列表并标记离线。
  Future<void> refresh() {
    final pending = _inFlight;
    if (pending != null) return pending;
    final future = _doRefresh();
    _inFlight = future;
    return future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    });
  }

  Future<void> _doRefresh() async {
    if (!_bootstrapped) await bootstrap();
    if (!ref.mounted) return;
    final uris = ref.read(announcementUrisProvider);
    if (uris.isEmpty) {
      if (!ref.mounted) return;
      state = state.copyWith(
        phase: AnnouncementPhase.ready,
        offline: false,
        error: null,
      );
      return;
    }
    if (!state.hasItems) {
      state = state.copyWith(phase: AnnouncementPhase.loading, error: null);
    }
    final network = ref.read(announcementNetworkProvider);
    final log = KesongLog.instance;
    AnnouncementFeed? feed;
    String? raw;
    Object? lastError;
    for (final uri in uris) {
      try {
        final text = await network.fetchText(uri);
        feed = parseAnnouncementFeed(text);
        raw = text;
        break;
      } catch (error) {
        lastError = error;
        log.warn(
          'announcement',
          'announcement.refresh.source_failed',
          message: error is AnnouncementException ? error.message : '公告清单解析失败',
          fields: <String, Object?>{
            'host': uri.host,
            'errorType': error.runtimeType.toString(),
          },
        );
      }
    }
    final now = ref.read(announcementClockProvider)();
    if (feed == null || raw == null) {
      _meta = _meta.copyWith(lastCheckedAt: now);
      await _writeMeta();
      if (!ref.mounted) return;
      if (state.hasItems) {
        state = state.copyWith(
          phase: AnnouncementPhase.ready,
          offline: true,
          error: null,
        );
      } else {
        state = state.copyWith(
          phase: AnnouncementPhase.error,
          offline: false,
          error: '网络好像开小差了',
        );
      }
      log.warn(
        'announcement',
        'announcement.refresh.failed',
        message: '公告拉取失败，已回退缓存或保持静默',
        fields: <String, Object?>{
          'hasCache': state.hasItems,
          'errorType': lastError?.runtimeType.toString() ?? 'unknown',
        },
      );
      return;
    }
    final current = await _resolveCurrentVersion();
    final items = activeAnnouncements(feed, now: now, current: current);
    await _writeCache(raw, now);
    _meta = _meta.copyWith(lastCheckedAt: now);
    await _writeMeta();
    if (!ref.mounted) return;
    state = state.copyWith(
      phase: AnnouncementPhase.ready,
      items: items,
      fetchedAt: now,
      fromCache: false,
      offline: false,
      error: null,
    );
    log.info(
      'announcement',
      'announcement.refresh.done',
      message: '公告清单已刷新',
      fields: <String, Object?>{'count': items.length},
    );
  }

  /// 自动检查：不显示加载态、失败完全静默，按间隔节流。
  Future<void> autoCheckIfDue({bool coldStart = false}) async {
    if (!ref.read(announcementAutoCheckEnabledProvider)) return;
    final uris = ref.read(announcementUrisProvider);
    if (uris.isEmpty) return;
    await bootstrap();
    if (!ref.mounted) return;
    final now = ref.read(announcementClockProvider)();
    // 节流期间也先按当前时间收起到期公告，避免停留在前台很久时过期条仍留在顶部。
    final stillActive = state.items
        .where(
          (item) =>
              !item.publishedAt.isAfter(now) &&
              (item.expireAt == null || now.isBefore(item.expireAt!)),
        )
        .toList(growable: false);
    if (stillActive.length != state.items.length) {
      state = state.copyWith(
        items: List<Announcement>.unmodifiable(stillActive),
      );
    }
    final last = _meta.lastCheckedAt;
    final interval = ref.read(announcementAutoCheckIntervalProvider);
    if (last != null && now.difference(last) < interval) return;
    await refresh();
  }

  Future<void> _commitMeta(AnnouncementMeta next) async {
    _meta = next;
    await _writeMeta();
  }

  /// 标记单条已读（展开公告卡片时调用）。
  Future<void> markRead(String id) async {
    if (!_bootstrapped) await bootstrap();
    if (!ref.mounted) return;
    if (_meta.read.containsKey(id)) return;
    final nowMs = ref.read(announcementClockProvider)().millisecondsSinceEpoch;
    final read = Map<String, int>.of(_meta.read)..[id] = nowMs;
    await _commitMeta(_meta.copyWith(read: AnnouncementMeta.pruneMap(read)));
    if (!ref.mounted) return;
    state = state.copyWith(readIds: Set<String>.unmodifiable(_meta.read.keys));
  }

  /// 全部已读：把当前列表的所有公告都标记为已读。
  Future<void> markAllRead() async {
    if (!_bootstrapped) await bootstrap();
    if (!ref.mounted) return;
    final nowMs = ref.read(announcementClockProvider)().millisecondsSinceEpoch;
    final read = Map<String, int>.of(_meta.read);
    var changed = false;
    for (final item in state.items) {
      if (read.containsKey(item.id)) continue;
      read[item.id] = nowMs;
      changed = true;
    }
    if (!changed) return;
    await _commitMeta(_meta.copyWith(read: AnnouncementMeta.pruneMap(read)));
    if (!ref.mounted) return;
    state = state.copyWith(readIds: Set<String>.unmodifiable(_meta.read.keys));
  }

  /// 顶部条 ×：只忽略这一条顶部提醒，不算已读、不消红点；同 id 不再顶出。
  Future<void> dismissBanner(String id) async {
    if (!_bootstrapped) await bootstrap();
    if (!ref.mounted) return;
    if (_meta.dismissed.containsKey(id)) return;
    final nowMs = ref.read(announcementClockProvider)().millisecondsSinceEpoch;
    final dismissed = Map<String, int>.of(_meta.dismissed)..[id] = nowMs;
    await _commitMeta(
      _meta.copyWith(dismissed: AnnouncementMeta.pruneMap(dismissed)),
    );
    if (!ref.mounted) return;
    state = state.copyWith(
      dismissedBannerIds: Set<String>.unmodifiable(_meta.dismissed.keys),
    );
  }
}
