import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../plugins/auth/plugin_account_manager.dart';
import '../plugins/auth/plugin_account_store.dart';
import '../plugins/manager/plugin_source_index.dart';

/// 某个播放来源的账号会员预判状态。
enum SourceMembershipStatus { active, inactive, unknown }

@immutable
class SourceMembership {
  const SourceMembership({required this.status, this.label});

  static const SourceMembership active = SourceMembership(
    status: SourceMembershipStatus.active,
  );
  static const SourceMembership inactive = SourceMembership(
    status: SourceMembershipStatus.inactive,
  );
  static const SourceMembership unknown = SourceMembership(
    status: SourceMembershipStatus.unknown,
  );

  final SourceMembershipStatus status;
  final String? label;

  bool get isActive => status == SourceMembershipStatus.active;
}

/// 所有来源的会员预判快照；按播放来源查询，而不是按当前激活账号。
@immutable
class SourceMembershipSnapshot {
  const SourceMembershipSnapshot({
    required this.bootstrapped,
    this.bySource = const <String, SourceMembership>{},
  });

  final bool bootstrapped;
  final Map<String, SourceMembership> bySource;

  SourceMembership forSource(String sourceId) {
    final value = bySource[sourceId];
    if (value != null) return value;
    return bootstrapped ? SourceMembership.inactive : SourceMembership.unknown;
  }
}

/// 由账号插件保存的会话资料推导会员预判：
/// 已登录且 `isMember == true` 才视为 active；未登录/非会员为 inactive；
/// 刷新失败或字段缺失为 unknown；会员/凭证到期按 inactive 处理。
SourceMembershipSnapshot sourceMembershipFromAccounts(
  PluginAccountsState accounts,
  int nowMs,
) {
  final bySource = <String, SourceMembership>{};
  for (final PluginAccountRecord record in accounts.accounts.values) {
    SourceMembership status;
    if (accounts.errors.containsKey(record.sourceId)) {
      status = SourceMembership.unknown;
    } else if (record.isMember == true) {
      status = record.isExpiredAt(nowMs)
          ? SourceMembership.inactive
          : SourceMembership.active;
    } else if (record.isMember == false) {
      status = SourceMembership.inactive;
    } else {
      final vipType = int.tryParse(record.vipType ?? '') ?? 0;
      status = vipType > 0 && !record.isExpiredAt(nowMs)
          ? SourceMembership.active
          : SourceMembership.unknown;
    }
    bySource[record.sourceId] = SourceMembership(
      status: status.status,
      label: record.membershipLabel,
    );
  }
  return SourceMembershipSnapshot(
    bootstrapped: accounts.bootstrapped,
    bySource: Map<String, SourceMembership>.unmodifiable(bySource),
  );
}

final sourceMembershipSnapshotProvider = Provider<SourceMembershipSnapshot>((
  ref,
) {
  final accounts = ref.watch(pluginAccountManagerProvider);
  final nowMs = ref.read(pluginClockProvider)();
  return sourceMembershipFromAccounts(accounts, nowMs);
});

/// 官方源在会员预期下失败时，用于后台重检账号会员状态。
/// 同一来源做冷却节流，避免个别歌曲官方失败时反复打账号接口。
final membershipRefreshProvider = Provider<Future<void> Function(String)>((
  ref,
) {
  const cooldownMs = 60 * 1000;
  final lastAttemptMs = <String, int>{};
  final clock = ref.read(pluginClockProvider);
  return (String sourceId) async {
    final nowMs = clock();
    final last = lastAttemptMs[sourceId];
    if (last != null && nowMs >= last && nowMs - last < cooldownMs) return;
    lastAttemptMs[sourceId] = nowMs;
    await ref.read(pluginAccountManagerProvider.notifier).refresh(sourceId);
  };
});
