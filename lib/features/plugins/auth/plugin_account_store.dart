import 'dart:convert';

import '../../../core/storage/key_value_store.dart';
import 'plugin_auth_models.dart';

/// KV 中保存的账号资料（`kesong.plugins.accounts.v1`，用户凭证不在这里）。
class PluginAccountRecord {
  const PluginAccountRecord({
    required this.sourceId,
    required this.userId,
    required this.updatedAt,
    this.nickname,
    this.avatarUrl,
    this.vipType,
    this.membershipLabel,
    this.isMember,
    this.expireAtMs,
  });

  final String sourceId;
  final String userId;
  final String? nickname;
  final String? avatarUrl;
  final String? vipType;
  final String? membershipLabel;
  final bool? isMember;
  final int? expireAtMs;
  final int updatedAt;

  bool isExpiredAt(int nowMs) =>
      expireAtMs != null && expireAtMs! > 0 && nowMs >= expireAtMs!;

  String get displayName =>
      nickname?.trim().isNotEmpty == true ? nickname!.trim() : userId;

  PluginAccountRecord copyWith({
    String? userId,
    String? nickname,
    String? avatarUrl,
    String? vipType,
    String? membershipLabel,
    bool? isMember,
    int? expireAtMs,
    int? updatedAt,
    Object? clearExpireAt = false,
  }) {
    final clear = clearExpireAt == true;
    return PluginAccountRecord(
      sourceId: sourceId,
      userId: userId ?? this.userId,
      nickname: nickname ?? this.nickname,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      vipType: vipType ?? this.vipType,
      membershipLabel: membershipLabel ?? this.membershipLabel,
      isMember: isMember ?? this.isMember,
      expireAtMs: clear ? null : (expireAtMs ?? this.expireAtMs),
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static PluginAccountRecord? fromJson(
    Object? raw, {
    required String sourceId,
  }) {
    if (raw is! Map) return null;
    final userIdRaw = raw['userId'];
    final userId = userIdRaw is String || userIdRaw is num
        ? userIdRaw.toString().trim()
        : '';
    if (userId.isEmpty) return null;
    String? text(Object? value) {
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final expireRaw = raw['expireAtMs'];
    final updatedRaw = raw['updatedAt'];
    return PluginAccountRecord(
      sourceId: sourceId,
      userId: userId,
      nickname: text(raw['nickname']),
      avatarUrl: text(raw['avatarUrl']),
      vipType: text(raw['vipType']),
      membershipLabel: text(raw['membershipLabel']),
      isMember: raw['isMember'] is bool ? raw['isMember'] as bool : null,
      expireAtMs: expireRaw is num && expireRaw >= 0 ? expireRaw.round() : null,
      updatedAt: updatedRaw is num && updatedRaw >= 0
          ? updatedRaw.round()
          : DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'userId': userId,
    'nickname': ?nickname,
    'avatarUrl': ?avatarUrl,
    'vipType': ?vipType,
    'membershipLabel': ?membershipLabel,
    'isMember': ?isMember,
    'expireAtMs': ?expireAtMs,
    'updatedAt': updatedAt,
  };

  factory PluginAccountRecord.fromSession({
    required String sourceId,
    required PluginAuthSession session,
    required int nowMs,
  }) {
    return PluginAccountRecord(
      sourceId: sourceId,
      userId: session.userId,
      nickname: session.nickname,
      avatarUrl: session.avatarUrl,
      vipType: session.vipType,
      membershipLabel: session.membershipLabel,
      isMember: session.isMember,
      expireAtMs: session.expireAtMs,
      updatedAt: nowMs,
    );
  }
}

/// `kesong.plugins.accounts.v1` 的读写小仓库，供账号管理器与卸载/清数据共用。
class PluginAccountStore {
  PluginAccountStore(this.kv);

  static const String key = 'kesong.plugins.accounts.v1';

  final KeyValueStore kv;

  Future<Map<String, PluginAccountRecord>> load() async {
    final raw = await kv.getString(key);
    if (raw == null || raw.trim().isEmpty) {
      return <String, PluginAccountRecord>{};
    }
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return <String, PluginAccountRecord>{};
    }
    if (decoded is! Map) return <String, PluginAccountRecord>{};
    final out = <String, PluginAccountRecord>{};
    decoded.forEach((sourceId, value) {
      if (sourceId is! String || sourceId.isEmpty) return;
      final record = PluginAccountRecord.fromJson(value, sourceId: sourceId);
      if (record != null) out[sourceId] = record;
    });
    return out;
  }

  Future<void> save(Map<String, PluginAccountRecord> accounts) async {
    final map = <String, Object?>{
      for (final entry in accounts.entries) entry.key: entry.value.toJson(),
    };
    if (map.isEmpty) {
      await kv.remove(key);
    } else {
      await kv.setString(key, jsonEncode(map));
    }
  }

  Future<void> removeSources(Iterable<String> sourceIds) async {
    final ids = sourceIds.toSet();
    if (ids.isEmpty) return;
    final accounts = await load();
    final before = accounts.length;
    accounts.removeWhere((sourceId, _) => ids.contains(sourceId));
    if (accounts.length != before) await save(accounts);
  }
}
