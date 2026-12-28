import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'update_manifest.dart';

/// 自动检查更新的本地元信息键：上次检查时间、已提醒版本、已忽略版本。
const String kUpdateMetaKey = 'kesong.update.meta.v1';

/// 内部版本标识（版本名 + 构建号）。只用于记住提醒/忽略的是哪一次构建，
/// 不展示给用户；开发通道同一版本名连续抬高构建号时也能区分。
String updateVersionKey({required String version, int? build}) =>
    build == null ? version : '$version+$build';

String updateManifestKey(UpdateManifest manifest) =>
    updateVersionKey(version: manifest.version, build: manifest.build);

@immutable
class UpdateMeta {
  const UpdateMeta({
    this.lastCheckedAt,
    this.notifiedVersion,
    this.dismissedVersion,
  });

  final DateTime? lastCheckedAt;

  /// 最近一次成功检查发现有新版的版本标识。
  final String? notifiedVersion;

  /// 用户点过「关闭更新条」的版本标识；同版本不再提醒，更高版本会重新提示。
  final String? dismissedVersion;

  bool get hasPendingNotice =>
      notifiedVersion != null && notifiedVersion != dismissedVersion;

  UpdateMeta copyWith({
    Object? lastCheckedAt = _unset,
    Object? notifiedVersion = _unset,
    Object? dismissedVersion = _unset,
  }) {
    return UpdateMeta(
      lastCheckedAt: identical(lastCheckedAt, _unset)
          ? this.lastCheckedAt
          : lastCheckedAt as DateTime?,
      notifiedVersion: identical(notifiedVersion, _unset)
          ? this.notifiedVersion
          : notifiedVersion as String?,
      dismissedVersion: identical(dismissedVersion, _unset)
          ? this.dismissedVersion
          : dismissedVersion as String?,
    );
  }

  /// 宽松解析：存储损坏、字段类型不对时回退为空，不影响更新检查。
  factory UpdateMeta.decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const UpdateMeta();
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const UpdateMeta();
    }
    if (decoded is! Map) return const UpdateMeta();
    DateTime? checkedAt;
    final rawMs = decoded['lastCheckedAtMs'];
    if (rawMs is num) {
      final ms = rawMs.toInt();
      if (ms > 0) checkedAt = DateTime.fromMillisecondsSinceEpoch(ms);
    }
    String? readText(Object? value) {
      if (value is! String) return null;
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    return UpdateMeta(
      lastCheckedAt: checkedAt,
      notifiedVersion: readText(decoded['notifiedVersion']),
      dismissedVersion: readText(decoded['dismissedVersion']),
    );
  }

  String encode() {
    return jsonEncode(<String, Object?>{
      'lastCheckedAtMs': lastCheckedAt?.millisecondsSinceEpoch,
      'notifiedVersion': notifiedVersion,
      'dismissedVersion': dismissedVersion,
    });
  }
}

const Object _unset = Object();
