import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/key_value_store.dart';

import '../plugins/auth/plugin_account_manager.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
import '../plugins/manager/plugin_manager.dart';
import 'active_account.dart';

export 'active_account.dart' show kCloudAccountSourceId;

bool _pluginCapabilityReady(Ref ref, String capability, String method) {
  final active = ref.watch(activeAccountProvider);
  if (!active.pluginReady || !active.state.isLoggedIn) return false;
  final sourceId = active.sourceId;
  final account = ref.watch(
    pluginAccountManagerProvider.select((state) => state.accounts[sourceId]),
  );
  if (account == null) return false;
  final gateway = ref.watch(pluginCloudGatewayProvider);
  return gateway.supports(sourceId, capability, method);
}

/// 当前账号来源已登录且 `library@1` 可用。
final pluginCloudLibraryActiveProvider = Provider<bool>((ref) {
  return _pluginCapabilityReady(ref, 'library@1', 'getUserPlaylists');
});

/// 当前账号来源已登录且 `recommendations@1` 可用。
final pluginCloudRecommendationsActiveProvider = Provider<bool>((ref) {
  return _pluginCapabilityReady(ref, 'recommendations@1', 'getFmTracks');
});

typedef RecommendationEntriesSnapshot = ({
  String sourceId,
  List<PluginRecommendationEntry> entries,
});

/// 发现页推荐入口的本地快照。
///
/// 冷启动时插件在首帧之后才恢复运行，若等插件返回再替换卡片，「猜你喜欢」
/// 会先显示成「私人 FM」再换成自己的底色，肉眼就是卡片底闪一下。这里把上次
/// 各来源的入口结果落盘，首帧先按缓存渲染，插件恢复后再静默刷新。
class DiscoveryEntriesCache {
  DiscoveryEntriesCache({
    String? initialLastSourceId,
    Map<String, List<PluginRecommendationEntry>>? bySource,
  }) : _lastSourceId = initialLastSourceId,
       _bySource = <String, List<PluginRecommendationEntry>>{
         for (final entry
             in (bySource ?? const <String, List<PluginRecommendationEntry>>{})
                 .entries)
           entry.key: List<PluginRecommendationEntry>.unmodifiable(entry.value),
       };

  static const String storageKey = 'kesong.discovery.entries.v1';

  String? _lastSourceId;
  final Map<String, List<PluginRecommendationEntry>> _bySource;
  String? _lastEncoded;

  String? get lastSourceId => _lastSourceId;

  List<PluginRecommendationEntry> entriesFor(String sourceId) =>
      _bySource[sourceId] ?? const <PluginRecommendationEntry>[];

  bool containsSource(String sourceId) => _bySource.containsKey(sourceId);

  RecommendationEntriesSnapshot? get latest {
    final sourceId = _lastSourceId;
    if (sourceId == null || sourceId.isEmpty) return null;
    return (sourceId: sourceId, entries: entriesFor(sourceId));
  }

  static Future<DiscoveryEntriesCache> load(KeyValueStore store) async {
    try {
      final raw = await store.getString(storageKey);
      if (raw == null || raw.trim().isEmpty) return DiscoveryEntriesCache();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return DiscoveryEntriesCache();
      final sourcesRaw = decoded['sources'];
      final bySource = <String, List<PluginRecommendationEntry>>{};
      if (sourcesRaw is Map) {
        for (final entry in sourcesRaw.entries) {
          final sourceId = '${entry.key}'.trim();
          if (sourceId.isEmpty || entry.value is! List) continue;
          final entries = <PluginRecommendationEntry>[];
          for (final rawEntry in entry.value as List) {
            final parsed = PluginRecommendationEntry.fromJson(rawEntry);
            if (parsed != null) entries.add(parsed);
          }
          bySource[sourceId] = entries;
        }
      }
      final lastRaw = decoded['lastSourceId'];
      final lastSourceId = lastRaw is String ? lastRaw.trim() : '';
      final cache = DiscoveryEntriesCache(
        initialLastSourceId: lastSourceId.isEmpty ? null : lastSourceId,
        bySource: bySource,
      );
      cache._lastEncoded = raw;
      return cache;
    } catch (_) {
      return DiscoveryEntriesCache();
    }
  }

  /// 记录某个来源最新一次解析结果，变化时才写盘。
  void record(
    KeyValueStore store,
    String sourceId,
    List<PluginRecommendationEntry> entries,
  ) {
    _lastSourceId = sourceId;
    _bySource[sourceId] = List<PluginRecommendationEntry>.unmodifiable(entries);
    final encoded = jsonEncode(<String, Object?>{
      'version': 1,
      'lastSourceId': _lastSourceId,
      'sources': <String, Object?>{
        for (final entry in _bySource.entries)
          entry.key: <Map<String, Object?>>[
            for (final item in entry.value) item.toJson(),
          ],
      },
    });
    if (encoded == _lastEncoded) return;
    _lastEncoded = encoded;
    unawaited(store.setString(storageKey, encoded).catchError((_) {}));
  }
}

/// 发现页推荐入口缓存；main 启动时会用预读结果覆盖，减少首帧闪烁。
final discoveryEntriesCacheProvider = Provider<DiscoveryEntriesCache>(
  (ref) => DiscoveryEntriesCache(),
);

/// 当前账号来源在发现页的动态推荐入口卡片（例如 QQ 音乐的猜你喜欢）。
///
/// 不要求登录：未登录也展示卡片，点按时走该来源的登录弹层；未实现该方法的来源
/// 返回空列表，宿主继续展示经典的「私人 FM」卡片。
final recommendationEntriesProvider =
    FutureProvider.autoDispose<RecommendationEntriesSnapshot>((ref) async {
      // 只关心来源与是否就绪：账号登录态 / 会员状态变化不应重复请求推荐入口。
      final active = ref.watch(
        activeAccountProvider.select(
          (value) => (sourceId: value.sourceId, pluginReady: value.pluginReady),
        ),
      );
      final selectedRaw = ref.watch(activeAccountSourceSelectionProvider);
      final selected = selectedRaw?.trim() ?? '';
      final pluginBootstrapped = ref.watch(
        pluginManagerProvider.select((state) => state.bootstrapped),
      );
      // 冷启动时上次选中的来源已恢复，但对应插件可能还没启动完，
      // activeAccountProvider 会暂时落到先启动的别家来源；这期间不请求、不写缓存，
      // 只按选中来源返回本地快照，避免把过渡来源记成 lastSourceId。
      final waitingForSelected =
          !pluginBootstrapped &&
          selected.isNotEmpty &&
          selected != active.sourceId;
      final sourceId = waitingForSelected ? selected : active.sourceId;
      final gateway = ref.watch(pluginCloudGatewayProvider);
      final cache = ref.read(discoveryEntriesCacheProvider);
      final store = ref.read(keyValueStoreProvider);
      if (!active.pluginReady || waitingForSelected) {
        // 冷启动插件尚未恢复时先复用对应来源的缓存，避免卡片底色闪动。
        if (cache.containsSource(sourceId)) {
          return (sourceId: sourceId, entries: cache.entriesFor(sourceId));
        }
        if (waitingForSelected) {
          return (
            sourceId: sourceId,
            entries: const <PluginRecommendationEntry>[],
          );
        }
        return cache.latest ??
            (sourceId: sourceId, entries: const <PluginRecommendationEntry>[]);
      }
      if (!gateway.supports(
        sourceId,
        'recommendations@1',
        'getRecommendationEntries',
      )) {
        cache.record(store, sourceId, const <PluginRecommendationEntry>[]);
        return (
          sourceId: sourceId,
          entries: const <PluginRecommendationEntry>[],
        );
      }
      try {
        final entries = await gateway.getRecommendationEntries(sourceId);
        if (ref.mounted && sourceId == active.sourceId) {
          cache.record(store, sourceId, entries);
        }
        return (sourceId: sourceId, entries: entries);
      } catch (_) {
        return (sourceId: sourceId, entries: cache.entriesFor(sourceId));
      }
    });

/// 当前账号来源已登录且 `mutations@1` 可用。
final pluginCloudMutationsActiveProvider = Provider<bool>((ref) {
  return _pluginCapabilityReady(ref, 'mutations@1', 'likeSong');
});

String? pluginCloudAccountUserId(Ref ref, {String? sourceId}) {
  final target = sourceId ?? ref.watch(activeAccountProvider).sourceId;
  return ref.watch(
    pluginAccountManagerProvider.select(
      (state) => state.accounts[target]?.userId,
    ),
  );
}

/// 当前账号来源是否支持官方「不喜欢」列表同步（酷狗、QQ 音乐及后续新增平台
/// 只要插件声明了 `mutations@1` 的 `getDislikes` / `editDislikes` 就支持）。
///
/// 未启用任何账号插件时仍按默认酷狗来源提示，方便引导用户登录酷狗。
final dislikeSyncSupportedProvider = Provider<bool>((ref) {
  final active = ref.watch(activeAccountProvider);
  if (!active.pluginReady) {
    return active.sourceId == kCloudAccountSourceId;
  }
  final gateway = ref.watch(pluginCloudGatewayProvider);
  return gateway.supports(active.sourceId, 'mutations@1', 'getDislikes') &&
      gateway.supports(active.sourceId, 'mutations@1', 'editDislikes');
});
