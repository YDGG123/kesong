import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/key_value_store.dart';
import '../player/data/device_identity.dart';
import '../plugins/auth/plugin_account_store.dart';
import '../plugins/capabilities/plugin_secrets.dart';
import 'data/secure_session_store.dart';

/// 酷狗旧登录态一次性转存标记（仅迁移代码使用，不进插件契约）。
const String kKugouSessionMigrationKey = 'kesong.kugou-session-migrated.v1';

/// 旧内置账号的登录身份与播放授权缓存键（仅迁移读取/清理）。
const String _kLoginIdentityKey = 'kesong.login.identity.v1';
const String _kLoginIdentityConcept = 'concept';
const String kKugouPlayAuthCacheKey = 'kesong.playauth.v1';

/// 把内置账号里的酷狗旧会话一次性转存为 `account.kugou` secrets，并作废旧
/// `kesong.playauth.v1` 播放授权缓存（由插件按自己的命名空间重建）。
///
/// 旧会话保留在安全存储里；迁移只写一次，失败可重试。
class KugouLegacySessionMigrator {
  KugouLegacySessionMigrator({
    required this.sessionStore,
    required this.store,
    required this.secrets,
    required this.accountStore,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final SecureSessionStore sessionStore;
  final KeyValueStore store;
  final PluginSecretsStore secrets;
  final PluginAccountStore accountStore;
  final DateTime Function() _now;

  Future<bool> migrateIfNeeded() async {
    try {
      if (await store.getString(kKugouSessionMigrationKey) == '1') {
        return false;
      }
    } catch (_) {}

    final session = await sessionStore.load();
    if (!session.isLoggedIn) return false;

    // 旧版标准版登录态本来就会被 AccountRepository.restore 清掉，不转存。
    String identity = '';
    try {
      identity = await store.getString(_kLoginIdentityKey) ?? '';
    } catch (_) {
      identity = '';
    }
    if (identity != _kLoginIdentityConcept) {
      return false;
    }

    final accounts = await accountStore.load();
    if (accounts.containsKey(kKugouMigratedSourceId)) {
      await store.remove(kKugouPlayAuthCacheKey);
      await _markDone();
      return false;
    }

    final device = await loadOrCreateDeviceIdentity(store);
    final credentials = <String, Object?>{
      'token': session.token,
      'userid': session.userid,
      'nickname': session.nickname,
      'avatar': session.avatar,
      'dfid': device.dfid,
      'mid': device.mid,
      'registered': device.registered,
    };
    const namespace = 'account.$kKugouMigratedSourceId';
    const slot = 'credentials';
    try {
      await secrets.set(namespace, slot, jsonEncode(credentials));
      final next = Map<String, PluginAccountRecord>.of(accounts);
      next[kKugouMigratedSourceId] = PluginAccountRecord(
        sourceId: kKugouMigratedSourceId,
        userId: session.userid,
        nickname: session.nickname.trim().isEmpty ? null : session.nickname,
        avatarUrl: session.avatar.trim().isEmpty ? null : session.avatar,
        updatedAt: _now().millisecondsSinceEpoch,
      );
      await accountStore.save(next);
    } catch (_) {
      try {
        await secrets.remove(namespace, slot);
      } catch (_) {}
      rethrow;
    }
    await store.remove(kKugouPlayAuthCacheKey);
    await _markDone();
    return true;
  }

  Future<void> _markDone() async {
    try {
      await store.setString(kKugouSessionMigrationKey, '1');
    } catch (_) {}
  }
}

const String kKugouMigratedSourceId = 'kugou';

final kugouLegacySessionMigratorProvider = Provider<KugouLegacySessionMigrator>(
  (ref) {
    final kv = ref.watch(keyValueStoreProvider);
    return KugouLegacySessionMigrator(
      sessionStore: ref.watch(secureSessionStoreProvider),
      store: kv,
      secrets: ref.watch(pluginSecretsStoreProvider),
      accountStore: PluginAccountStore(kv),
    );
  },
);
