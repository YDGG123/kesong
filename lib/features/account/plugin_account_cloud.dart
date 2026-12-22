import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../plugins/auth/plugin_account_manager.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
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

/// 当前账号来源在发现页的动态推荐入口卡片（例如 QQ 音乐的猜你喜欢）。
final recommendationEntriesProvider =
    FutureProvider.autoDispose<
      ({String sourceId, List<PluginRecommendationEntry> entries})
    >((ref) async {
      final active = ref.watch(activeAccountProvider);
      final sourceId = active.sourceId;
      final gateway = ref.watch(pluginCloudGatewayProvider);
      if (!active.pluginReady) {
        return (
          sourceId: sourceId,
          entries: const <PluginRecommendationEntry>[],
        );
      }
      if (!gateway.supports(
        sourceId,
        'recommendations@1',
        'getRecommendationEntries',
      )) {
        return (
          sourceId: sourceId,
          entries: const <PluginRecommendationEntry>[],
        );
      }
      try {
        return (
          sourceId: sourceId,
          entries: await gateway.getRecommendationEntries(sourceId),
        );
      } catch (_) {
        return (
          sourceId: sourceId,
          entries: const <PluginRecommendationEntry>[],
        );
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

/// 当前账号来源是否支持官方「不喜欢」列表同步（目前只有酷狗实现）。
final dislikeSyncSupportedProvider = Provider<bool>((ref) {
  final active = ref.watch(activeAccountProvider);
  if (!active.pluginReady) {
    return active.sourceId == kCloudAccountSourceId;
  }
  if (!active.state.isLoggedIn) {
    return active.sourceId == kCloudAccountSourceId;
  }
  if (!ref.watch(pluginCloudMutationsActiveProvider)) return false;
  final gateway = ref.watch(pluginCloudGatewayProvider);
  return gateway.supports(active.sourceId, 'mutations@1', 'getDislikes');
});
