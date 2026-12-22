import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/account/data/secure_session_store.dart';
import 'package:kesong/features/account/kugou_session_migration.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';

import 'support/plugin_test_support.dart';

class _FailingSecrets implements PluginSecretsStore {
  bool failSet = false;
  final MemoryPluginSecrets inner = MemoryPluginSecrets();

  @override
  Future<String?> get(String namespace, String slot) =>
      inner.get(namespace, slot);

  @override
  Future<void> set(String namespace, String slot, String value) async {
    if (failSet) throw StateError('secrets boom');
    await inner.set(namespace, slot, value);
  }

  @override
  Future<void> remove(String namespace, String slot) =>
      inner.remove(namespace, slot);

  @override
  Future<void> clearNamespace(String namespace) =>
      inner.clearNamespace(namespace);
}

void main() {
  Future<
    ({
      MemoryKeyValueStore kv,
      MemorySecureSessionStore session,
      _FailingSecrets secrets,
      PluginAccountStore accounts,
      KugouLegacySessionMigrator migrator,
    })
  >
  build() async {
    final kv = MemoryKeyValueStore();
    final session = MemorySecureSessionStore();
    final secrets = _FailingSecrets();
    final accounts = PluginAccountStore(kv);
    final migrator = KugouLegacySessionMigrator(
      sessionStore: session,
      store: kv,
      secrets: secrets,
      accountStore: accounts,
      now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    return (
      kv: kv,
      session: session,
      secrets: secrets,
      accounts: accounts,
      migrator: migrator,
    );
  }

  test('把旧会话转存 account.kugou secrets，并作废旧 playauth 缓存', () async {
    final h = await build();
    h.session.session = const AccountSession(
      token: 'legacy-token',
      userid: '19898845173',
      nickname: '哥哥',
      avatar: 'https://img.example.com/a.jpg',
    );
    await h.kv.setString('kesong.login.identity.v1', 'concept');
    await h.kv.setString(
      'kesong.device.v1',
      jsonEncode({'dfid': 'DF1', 'mid': 'MID1', 'registered': true}),
    );
    await h.kv.setString(kKugouPlayAuthCacheKey, 'old-auth');

    expect(await h.migrator.migrateIfNeeded(), isTrue);

    final raw = await h.secrets.get('account.kugou', 'credentials');
    expect(raw, isNotNull);
    final creds = jsonDecode(raw!) as Map<String, dynamic>;
    expect(creds['token'], 'legacy-token');
    expect(creds['userid'], '19898845173');
    expect(creds['nickname'], '哥哥');
    expect(creds['avatar'], 'https://img.example.com/a.jpg');
    expect(creds['dfid'], 'DF1');
    expect(creds['mid'], 'MID1');
    expect(creds['registered'], isTrue);

    final saved = await h.accounts.load();
    expect(saved['kugou']!.userId, '19898845173');
    expect(saved['kugou']!.nickname, '哥哥');
    expect(saved['kugou']!.avatarUrl, 'https://img.example.com/a.jpg');
    expect(saved['kugou']!.updatedAt, 1700000000000);

    expect(await h.kv.getString(kKugouPlayAuthCacheKey), isNull);
    expect(await h.kv.getString(kKugouSessionMigrationKey), '1');

    // 内置会话保留，供回滚继续使用。
    expect((await h.session.load()).token, 'legacy-token');

    // 幂等：第二次不再写。
    await h.secrets.set('account.kugou', 'credentials', 'kept');
    expect(await h.migrator.migrateIfNeeded(), isFalse);
    expect(await h.secrets.get('account.kugou', 'credentials'), 'kept');
  });

  test('旧标准版标记不转存，也不写迁移完成标记；升级后仍可迁', () async {
    final h = await build();
    h.session.session = const AccountSession(token: 'old', userid: 'u0');
    await h.kv.setString('kesong.login.identity.v1', 'standard');
    expect(await h.migrator.migrateIfNeeded(), isFalse);
    expect(await h.secrets.get('account.kugou', 'credentials'), isNull);
    expect(await h.kv.getString(kKugouSessionMigrationKey), isNull);

    await h.kv.setString('kesong.login.identity.v1', 'concept');
    expect(await h.migrator.migrateIfNeeded(), isTrue);
    expect(await h.secrets.get('account.kugou', 'credentials'), isNotNull);
  });

  test('没有旧会话 / 已有 account.kugou 时不覆盖', () async {
    final h = await build();
    expect(await h.migrator.migrateIfNeeded(), isFalse);
    expect(await h.kv.getString(kKugouSessionMigrationKey), isNull);

    h.session.session = const AccountSession(token: 'new', userid: 'u2');
    await h.kv.setString('kesong.login.identity.v1', 'concept');
    await h.accounts.save(<String, PluginAccountRecord>{
      'kugou': const PluginAccountRecord(
        sourceId: 'kugou',
        userId: 'existing-user',
        updatedAt: 1,
      ),
    });
    await h.secrets.set('account.kugou', 'credentials', '{"token":"existing"}');
    await h.kv.setString(kKugouPlayAuthCacheKey, 'old-auth');

    expect(await h.migrator.migrateIfNeeded(), isFalse);
    expect(
      await h.secrets.get('account.kugou', 'credentials'),
      '{"token":"existing"}',
    );
    expect((await h.accounts.load())['kugou']!.userId, 'existing-user');
    expect(await h.kv.getString(kKugouPlayAuthCacheKey), isNull);
    expect(await h.kv.getString(kKugouSessionMigrationKey), '1');
  });

  test('写 secrets 失败不落账号资料与完成标记，清掉半成品，可重试', () async {
    final h = await build();
    h.session.session = const AccountSession(token: 'legacy', userid: 'u3');
    await h.kv.setString('kesong.login.identity.v1', 'concept');
    h.secrets.failSet = true;
    await expectLater(h.migrator.migrateIfNeeded(), throwsStateError);
    expect(await h.secrets.get('account.kugou', 'credentials'), isNull);
    expect((await h.accounts.load()).containsKey('kugou'), isFalse);
    expect(await h.kv.getString(kKugouSessionMigrationKey), isNull);

    h.secrets.failSet = false;
    expect(await h.migrator.migrateIfNeeded(), isTrue);
    expect(await h.secrets.get('account.kugou', 'credentials'), isNotNull);
  });
}
