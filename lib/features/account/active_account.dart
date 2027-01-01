import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/storage/key_value_store.dart';
import '../player/data/prefs.dart';
import '../plugins/auth/plugin_account_manager.dart';
import '../plugins/manager/plugin_manager.dart';
import '../plugins/ui/plugin_login_sheet.dart';
import 'models/account_models.dart';
import 'recommended_playlists_cache.dart';

/// 历史默认账号来源（酷狗官方插件）。旧测试和缓存兼容都使用这个值。
const String kCloudAccountSourceId = 'kugou';

/// 记住用户在多个账号插件之间选中的来源。
const String kActiveAccountSourceKey = 'kesong.account.activeSource.v1';

/// 一个声明了 `auth@1` 的账号来源（运行中或已安装但停用）。
@immutable
class AccountSourceOption {
  const AccountSourceOption({
    required this.sourceId,
    required this.pluginId,
    required this.name,
    required this.shortName,
    required this.loggedIn,
    required this.running,
    this.supportsDailyVip = false,
  });

  final String sourceId;
  final String pluginId;

  /// 清单里的来源名，例如「酷狗音乐」「QQ 音乐」。
  final String name;

  /// 清单里的来源短名，例如「酷狗」「QQ」。
  final String shortName;
  final bool loggedIn;
  final bool running;
  final bool supportsDailyVip;

  /// 账号展示名：酷狗沿用「酷狗」，其他来源使用清单名称。
  String get accountLabel {
    final trimmed = name.trim();
    if (sourceId == kCloudAccountSourceId) return '酷狗';
    if (trimmed.isNotEmpty) return trimmed;
    final short = shortName.trim();
    return short.isNotEmpty ? short : sourceId;
  }
}

/// 账号视图状态（由当前选中的账号插件来源推导）。
@immutable
class AccountState {
  const AccountState({
    this.session = AccountSession.empty,
    this.ready = false,
    this.vip,
    this.vipLoading = false,
    this.vipError,
    this.accountLabel = '酷狗',
  });

  final AccountSession session;
  final bool ready;
  final VipInfo? vip;
  final bool vipLoading;
  final String? vipError;

  /// 当前账号来源的展示名（「酷狗」「QQ 音乐」）。
  final String accountLabel;

  bool get isLoggedIn => session.isLoggedIn;
  String get displayName {
    if (!isLoggedIn) return '还没登录';
    if (session.nickname.isNotEmpty) return session.nickname;
    return '$accountLabel用户 ${session.userid}';
  }
}

/// 当前生效的账号视图：在多个账号插件来源中按用户选择或自动规则落一个。
@immutable
class ActiveAccount {
  const ActiveAccount({
    required this.state,
    this.pluginId,
    this.sourceId = kCloudAccountSourceId,
    this.sourceName = '酷狗',
    this.shortName = '酷狗',
    this.sources = const <AccountSourceOption>[],
    this.installedAccountNames = const <String>[],
    this.supportsDailyVip = true,
  });

  final AccountState state;

  /// 当前来源对应的运行中插件 id；插件未安装或未运行时为 null。
  final String? pluginId;
  final String sourceId;

  /// 账号展示名（「酷狗」「QQ 音乐」）。
  final String sourceName;
  final String shortName;

  /// 当前可切换的运行中账号来源。
  final List<AccountSourceOption> sources;

  /// 已安装（含停用）的账号来源名称，用于未启用时的引导提示。
  final List<String> installedAccountNames;

  /// 当前账号插件是否实现 `auth@1.claimDailyVip`。
  final bool supportsDailyVip;

  bool get pluginReady => pluginId != null;
  bool get hasMultipleSources => sources.length > 1;
}

/// main() 在首帧前预读的上次选中账号来源，避免冷启动先落到默认来源。
final initialAccountSourceProvider = Provider<String?>((ref) => null);

final activeAccountSourceSelectionProvider =
    NotifierProvider<ActiveAccountSourceSelectionNotifier, String?>(
      ActiveAccountSourceSelectionNotifier.new,
    );

/// 是否已完成启动时的账号来源恢复。发现页用它判断首帧该先显示本地缓存，
final activeAccountSourceRestoredProvider =
    NotifierProvider<ActiveAccountSourceRestoredNotifier, bool>(
      ActiveAccountSourceRestoredNotifier.new,
    );

class ActiveAccountSourceRestoredNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void markRestored() {
    if (!state) state = true;
  }
}

/// 持久化用户选中的账号来源；未选过时由 [activeAccountProvider] 自动挑选。
class ActiveAccountSourceSelectionNotifier extends Notifier<String?> {
  bool _userSelected = false;

  @override
  String? build() {
    _userSelected = false;
    final initial = ref.read(initialAccountSourceProvider)?.trim() ?? '';
    if (initial.isNotEmpty) {
      // 首帧前已拿到上次选中的来源：立即生效，只要补一个微任务标记恢复完成。
      Future<void>.microtask(() {
        if (ref.mounted) {
          ref.read(activeAccountSourceRestoredProvider.notifier).markRestored();
        }
      });
      return initial;
    }
    unawaited(_restore());
    return null;
  }

  Future<void> _restore() async {
    try {
      final value = await ref
          .read(keyValueStoreProvider)
          .getString(kActiveAccountSourceKey);
      if (!ref.mounted || _userSelected) return;
      final trimmed = value?.trim() ?? '';
      if (trimmed.isNotEmpty) state = trimmed;
    } catch (_) {
      // 读取失败就按自动规则选择。
    } finally {
      if (ref.mounted) {
        ref.read(activeAccountSourceRestoredProvider.notifier).markRestored();
      }
    }
  }

  Future<void> select(String sourceId) async {
    final trimmed = sourceId.trim();
    if (trimmed.isEmpty) return;
    _userSelected = true;
    state = trimmed;
    ref.read(activeAccountSourceRestoredProvider.notifier).markRestored();
    try {
      await ref
          .read(keyValueStoreProvider)
          .setString(kActiveAccountSourceKey, trimmed);
    } catch (_) {
      // 持久化失败不影响本次会话内切换。
    }
  }
}

AccountSourceOption? _firstWhereOrNull(
  Iterable<AccountSourceOption> items,
  bool Function(AccountSourceOption) test,
) {
  for (final item in items) {
    if (test(item)) return item;
  }
  return null;
}

/// 已安装插件声明的账号来源（同 sourceId 只保留一个，运行中的优先）。
final accountSourceOptionsProvider = Provider<List<AccountSourceOption>>((ref) {
  final manager = ref.watch(pluginManagerProvider);
  final accounts = ref.watch(pluginAccountManagerProvider);
  final notifier = ref.read(pluginManagerProvider.notifier);
  final bySource = <String, AccountSourceOption>{};
  for (final entry in manager.entries) {
    final manifest = entry.manifest;
    if (manifest == null) continue;
    final running = entry.status == PluginStatus.running;
    for (final source in manifest.sources) {
      if (!source.requires.contains('auth@1')) continue;
      final existing = bySource[source.id];
      if (existing != null && (existing.running || !running)) continue;
      var supportsDailyVip = false;
      if (running) {
        final cap = notifier.sourceCapability(entry.id, source.id, 'auth@1');
        supportsDailyVip = cap?.hasMethod('claimDailyVip') ?? false;
      }
      bySource[source.id] = AccountSourceOption(
        sourceId: source.id,
        pluginId: entry.record.id,
        name: source.name,
        shortName: source.shortName,
        loggedIn: accounts.accounts.containsKey(source.id),
        running: running,
        supportsDailyVip: supportsDailyVip,
      );
    }
  }
  return List<AccountSourceOption>.unmodifiable(bySource.values);
});

AccountState _stateFromPluginAccount(
  PluginAccountsState accounts,
  AccountSourceOption source,
) {
  final sourceId = source.sourceId;
  final label = source.accountLabel;
  final record = accounts.accounts[sourceId];
  if (record == null) {
    return AccountState(
      ready: accounts.bootstrapped,
      vipError: accounts.errors[sourceId],
      accountLabel: label,
    );
  }
  final session = AccountSession(
    token: 'plugin:$sourceId',
    userid: record.userId,
    nickname: record.nickname ?? '',
    avatar: record.avatarUrl ?? '',
  );
  final hasVipInfo =
      record.isMember != null ||
      record.membershipLabel != null ||
      record.vipType != null;
  VipInfo? vip;
  if (hasVipInfo) {
    final isMember = record.isMember ?? false;
    final vipTypeRaw = int.tryParse(record.vipType ?? '') ?? 0;
    vip = VipInfo(
      vipType: isMember ? (vipTypeRaw > 0 ? vipTypeRaw : 1) : 0,
      expireAt: record.expireAtMs ?? 0,
      label: record.membershipLabel?.trim().isNotEmpty == true
          ? record.membershipLabel!.trim()
          : (isMember ? '$label会员' : '普通用户'),
      concept: sourceId == kCloudAccountSourceId,
    );
  }
  return AccountState(
    session: session,
    ready: accounts.bootstrapped,
    vip: vip,
    vipLoading: accounts.refreshing.contains(sourceId),
    vipError: accounts.errors[sourceId],
    accountLabel: label,
  );
}

final activeAccountProvider = Provider<ActiveAccount>((ref) {
  final allSources = ref.watch(accountSourceOptionsProvider);
  final accounts = ref.watch(pluginAccountManagerProvider);
  final selected = ref.watch(activeAccountSourceSelectionProvider);
  final running = allSources.where((source) => source.running).toList();
  final installedNames = allSources
      .map((source) => source.accountLabel)
      .where((name) => name.isNotEmpty)
      .toSet()
      .toList(growable: false);

  AccountSourceOption? current;
  if (selected != null) {
    current = _firstWhereOrNull(running, (s) => s.sourceId == selected);
  }
  if (current == null && running.isNotEmpty) {
    // 优先沿用酷狗（旧版主账号），否则优先已登录的来源，再退到第一个可用来源。
    current =
        _firstWhereOrNull(
          running,
          (s) => s.sourceId == kCloudAccountSourceId && s.loggedIn,
        ) ??
        _firstWhereOrNull(running, (s) => s.loggedIn) ??
        _firstWhereOrNull(
          running,
          (s) => s.sourceId == kCloudAccountSourceId,
        ) ??
        running.first;
  }

  if (current == null) {
    return ActiveAccount(
      state: AccountState(ready: accounts.bootstrapped, accountLabel: '账号'),
      sources: const <AccountSourceOption>[],
      installedAccountNames: installedNames,
      supportsDailyVip: false,
    );
  }

  return ActiveAccount(
    state: _stateFromPluginAccount(accounts, current),
    pluginId: current.pluginId,
    sourceId: current.sourceId,
    sourceName: current.accountLabel,
    shortName: current.shortName,
    sources: List<AccountSourceOption>.unmodifiable(running),
    installedAccountNames: installedNames,
    supportsDailyVip: current.supportsDailyVip,
  );
});

Future<void> selectActiveAccountSource(WidgetRef ref, String sourceId) {
  return ref
      .read(activeAccountSourceSelectionProvider.notifier)
      .select(sourceId);
}

/// 弹出当前生效账号的登录弹层：按 active source 走对应插件 `auth@1`。
Future<bool> showActiveLoginSheet(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  await container.read(pluginAccountManagerProvider.notifier).bootstrap();
  if (!context.mounted) return false;
  final active = container.read(activeAccountProvider);
  if (active.pluginId == null) {
    final names = active.installedAccountNames;
    final which = names.isEmpty ? '' : '${names.join(" / ")}账号插件';
    final message = which.isEmpty
        ? '请先在「我的」右上角「插件」中启用账号插件'
        : '请先在「我的」右上角「插件」中启用$which';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    return false;
  }
  final record = await showPluginLoginSheet(
    context,
    pluginId: active.pluginId!,
    sourceId: active.sourceId,
    sourceName: active.sourceName,
  );
  return record != null;
}

Future<void> logoutActiveAccount(ProviderContainer container) async {
  final sourceId = container.read(activeAccountProvider).sourceId;
  await container.read(pluginAccountManagerProvider.notifier).logout(sourceId);
  try {
    await container
        .read(keyValueStoreProvider)
        .remove(recommendedPlaylistsCacheKeyFor(sourceId));
  } catch (_) {
    // 清缓存失败不影响退出登录。
  }
}

Future<void> refreshActiveAccount(ProviderContainer container) async {
  final sourceId = container.read(activeAccountProvider).sourceId;
  await container.read(pluginAccountManagerProvider.notifier).refresh(sourceId);
}

Future<void> logoutActiveAccountRef(WidgetRef ref) {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  return logoutActiveAccount(container);
}

Future<void> refreshActiveAccountRef(WidgetRef ref) {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  return refreshActiveAccount(container);
}

/// 领取每日概念版 VIP：走当前账号插件 `auth@1.claimDailyVip`（酷狗支持）。
Future<String> claimDailyVipActive(ProviderContainer container) async {
  final sourceId = container.read(activeAccountProvider).sourceId;
  final result = await container
      .read(pluginAccountManagerProvider.notifier)
      .claimDailyVip(sourceId);
  await container.read(pluginAccountManagerProvider.notifier).refresh(sourceId);
  return result.message;
}

Future<String> claimDailyVipActiveRef(WidgetRef ref) {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  return claimDailyVipActive(container);
}
