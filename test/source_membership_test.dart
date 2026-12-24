import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/account/source_membership.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart'
    show pluginClockProvider;

import 'support/plugin_account_fakes.dart';

class _CountingAccountsNotifier extends FakePluginAccountsNotifier {
  _CountingAccountsNotifier() : super(loggedIn: true, sourceId: 'kugou');

  final List<String> refreshCalls = <String>[];

  @override
  Future<PluginAccountRecord?> refresh(String sourceId) async {
    refreshCalls.add(sourceId);
    return state.accounts[sourceId];
  }
}

PluginAccountRecord _record(
  String sourceId, {
  bool? isMember,
  String? vipType,
  int? expireAtMs,
  String? membershipLabel,
}) {
  return PluginAccountRecord(
    sourceId: sourceId,
    userId: 'u_$sourceId',
    updatedAt: 0,
    isMember: isMember,
    vipType: vipType,
    expireAtMs: expireAtMs,
    membershipLabel: membershipLabel,
  );
}

void main() {
  group('来源会员预判 SourceMembership', () {
    const nowMs = 1000000;

    test('账号未初始化时缺失来源为 unknown，初始化后无账号来源为 inactive', () {
      const loading = PluginAccountsState();
      final loadingSnapshot = sourceMembershipFromAccounts(loading, nowMs);
      expect(
        loadingSnapshot.forSource('kugou').status,
        SourceMembershipStatus.unknown,
      );
      expect(loadingSnapshot.forSource('kugou').isActive, isFalse);

      const bootstrapped = PluginAccountsState(bootstrapped: true);
      final snapshot = sourceMembershipFromAccounts(bootstrapped, nowMs);
      expect(
        snapshot.forSource('kugou').status,
        SourceMembershipStatus.inactive,
      );
      expect(snapshot.forSource('kugou').isActive, isFalse);
    });

    test('按播放来源分别判定，不会把 QQ 会员身份套到酷狗', () {
      final state = PluginAccountsState(
        bootstrapped: true,
        accounts: <String, PluginAccountRecord>{
          'qq': _record(
            'qq',
            isMember: true,
            expireAtMs: nowMs + 60000,
            membershipLabel: 'QQ 绿钻',
          ),
          'kugou': _record('kugou', isMember: false),
          'kuwo': _record('kuwo'),
        },
      );
      final snapshot = sourceMembershipFromAccounts(state, nowMs);
      expect(snapshot.forSource('qq').status, SourceMembershipStatus.active);
      expect(snapshot.forSource('qq').label, 'QQ 绿钻');
      expect(
        snapshot.forSource('kugou').status,
        SourceMembershipStatus.inactive,
      );
      expect(snapshot.forSource('kuwo').status, SourceMembershipStatus.unknown);
    });

    test('会员到期按 inactive；刷新失败或字段缺失按 unknown', () {
      final state = PluginAccountsState(
        bootstrapped: true,
        accounts: <String, PluginAccountRecord>{
          'expired': _record('expired', isMember: true, expireAtMs: nowMs - 1),
          'unknownBecauseError': _record(
            'unknownBecauseError',
            isMember: true,
            expireAtMs: nowMs + 60000,
          ),
          'vipTypeOnly': _record('vipTypeOnly', vipType: '2'),
          'zeroVipType': _record('zeroVipType', vipType: '0'),
          'noMemberField': _record('noMemberField', membershipLabel: '普通用户'),
        },
        errors: const <String, String>{'unknownBecauseError': '网络失败'},
      );
      final snapshot = sourceMembershipFromAccounts(state, nowMs);
      expect(
        snapshot.forSource('expired').status,
        SourceMembershipStatus.inactive,
      );
      expect(
        snapshot.forSource('unknownBecauseError').status,
        SourceMembershipStatus.unknown,
      );
      expect(
        snapshot.forSource('vipTypeOnly').status,
        SourceMembershipStatus.active,
      );
      expect(
        snapshot.forSource('zeroVipType').status,
        SourceMembershipStatus.unknown,
      );
      expect(
        snapshot.forSource('noMemberField').status,
        SourceMembershipStatus.unknown,
      );
    });

    test('非会员账号不受过期时间缺失影响', () {
      final state = PluginAccountsState(
        bootstrapped: true,
        accounts: <String, PluginAccountRecord>{
          'kugou': _record('kugou', isMember: false, expireAtMs: nowMs + 1),
        },
      );
      final snapshot = sourceMembershipFromAccounts(state, nowMs);
      expect(
        snapshot.forSource('kugou').status,
        SourceMembershipStatus.inactive,
      );
    });

    test('会员状态后台重检按来源冷却节流，冷却期后允许再次刷新', () async {
      var nowMs = 1000;
      final accounts = _CountingAccountsNotifier();
      final container = ProviderContainer(
        overrides: [
          pluginClockProvider.overrideWithValue(() => nowMs),
          pluginAccountManagerProvider.overrideWith(() => accounts),
        ],
      );
      addTearDown(container.dispose);
      final refresh = container.read(membershipRefreshProvider);

      await refresh('kugou');
      expect(accounts.refreshCalls, <String>['kugou']);

      nowMs += 30 * 1000;
      await refresh('kugou');
      expect(accounts.refreshCalls, <String>['kugou']);

      nowMs += 31 * 1000;
      await refresh('kugou');
      expect(accounts.refreshCalls, <String>['kugou', 'kugou']);
    });
  });
}
