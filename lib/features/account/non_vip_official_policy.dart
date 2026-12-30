import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/models/track.dart';
import '../plugins/auth/plugin_account_manager.dart';
import 'active_account.dart';
import 'source_membership.dart';

/// 非会员时官方取流让位给补源的范围。
enum NonVipOfficialSkipMode {
  /// 当前账号来源的官方歌曲全部先补源，官方只在补源未取得完整流后兜底。
  allOfficialTracks,

  /// 只对明确标记 VIP 的曲目先补源，免费曲目仍按原策略走官方。
  vipTracksOnly,
}

/// 当前生效的让位策略。
final nonVipOfficialSkipModeProvider = Provider<NonVipOfficialSkipMode>(
  (ref) => NonVipOfficialSkipMode.vipTracksOnly,
);

typedef OfficialLastPolicy = bool Function(Track track);

/// 判断某首歌是否走「补源优先、官方短时保留后兜底」。
final nonVipOfficialLastForTrackProvider = Provider<OfficialLastPolicy>((ref) {
  final mode = ref.watch(nonVipOfficialSkipModeProvider);
  final activeSourceId = ref.watch(activeAccountProvider).sourceId;
  final accounts = ref.watch(pluginAccountManagerProvider);
  final memberships = ref.watch(sourceMembershipSnapshotProvider);
  return (Track track) {
    if (track.source.id != activeSourceId) return false;
    if (!accounts.accounts.containsKey(activeSourceId)) return false;
    final membership = memberships.forSource(activeSourceId);
    if (membership.status != SourceMembershipStatus.inactive) return false;
    if (mode == NonVipOfficialSkipMode.vipTracksOnly && !track.vip) {
      return false;
    }
    return true;
  };
});
