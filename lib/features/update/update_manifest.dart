import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/app_info.dart';

/// 更新流程里给用户看的错误：message 已经是可直接展示的中文。
class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

class UpdatePermissionException extends UpdateException {
  const UpdatePermissionException(super.message);
}

class UpdateCancelled implements Exception {
  const UpdateCancelled();

  @override
  String toString() => '下载已取消';
}

enum UpdatePlatform {
  ios,
  android;

  static UpdatePlatform get current {
    // 非 iOS 环境（Android 为主；桌面测试时也按 Android 处理）。
    return defaultTargetPlatform == TargetPlatform.iOS
        ? UpdatePlatform.ios
        : UpdatePlatform.android;
  }

  String get artifactKey => this == UpdatePlatform.ios ? 'ios' : 'android';
}

bool _isHttpUri(Uri? uri) =>
    uri != null &&
    uri.hasScheme &&
    (uri.scheme == 'https' || uri.scheme == 'http') &&
    uri.host.isNotEmpty;

class UpdateArtifact {
  const UpdateArtifact({
    required this.url,
    this.mirrors = const <String>[],
    this.sha256,
    this.size,
    this.fileName,
  });

  final String url;

  /// 安装包镜像地址（同一文件、同一份校验值），主地址下载失败时按顺序尝试。
  final List<String> mirrors;

  final String? sha256;
  final int? size;
  final String? fileName;

  Uri get uri => Uri.parse(url);

  /// 主地址在前，随后是去重后的镜像地址。
  List<Uri> get downloadUris => <Uri>[
    Uri.parse(url),
    ...mirrors.map(Uri.parse),
  ];

  factory UpdateArtifact.fromJson(Object? raw, String key) {
    if (raw is! Map) {
      throw UpdateException('更新清单里的 $key 安装包信息格式不对');
    }
    final url = (raw['url'] as Object?)?.toString().trim() ?? '';
    if (url.isEmpty) {
      throw UpdateException('更新清单缺少 $key 安装包下载地址');
    }
    final uri = Uri.tryParse(url);
    if (!_isHttpUri(uri)) {
      throw UpdateException('更新清单里的 $key 安装包地址无效');
    }
    final mirrorUris = <String>[];
    final rawMirrors = raw['mirrors'];
    if (rawMirrors is List) {
      for (final item in rawMirrors) {
        final mirror = item?.toString().trim() ?? '';
        if (mirror.isEmpty) continue;
        final parsed = Uri.tryParse(mirror);
        // 镜像地址写错或不是 http/https 时直接忽略，不影响主地址与其它镜像。
        if (!_isHttpUri(parsed)) continue;
        final normalized = parsed.toString();
        if (normalized == uri.toString() || mirrorUris.contains(normalized)) {
          continue;
        }
        mirrorUris.add(normalized);
      }
    }
    final rawSha = (raw['sha256'] as Object?)?.toString().trim();
    final sha = (rawSha == null || rawSha.isEmpty)
        ? null
        : rawSha.toLowerCase();
    if (sha != null && !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
      throw UpdateException('更新清单里的 $key 安装包校验值格式不对');
    }
    int? size;
    final rawSize = raw['size'];
    if (rawSize is num) {
      size = rawSize.toInt();
    } else if (rawSize is String) {
      size = int.tryParse(rawSize.trim());
    }
    if (size != null && size <= 0) size = null;
    final rawName = (raw['fileName'] as Object?)?.toString().trim();
    return UpdateArtifact(
      url: uri.toString(),
      mirrors: List<String>.unmodifiable(mirrorUris),
      sha256: sha,
      size: size,
      fileName: (rawName == null || rawName.isEmpty) ? null : rawName,
    );
  }
}

/// 把原生上报的 ABI 与清单里的键统一成 Android 标准 ABI 名。
String? normalizeAndroidAbi(String? raw) {
  final value = raw?.trim().toLowerCase() ?? '';
  if (value.isEmpty) return null;
  switch (value) {
    case 'arm64-v8a':
    case 'arm64':
    case 'aarch64':
      return 'arm64-v8a';
    case 'armeabi-v7a':
    case 'armv7':
    case 'armv7a':
    case 'armeabi':
      return 'armeabi-v7a';
    case 'x86_64':
    case 'x64':
      return 'x86_64';
    case 'x86':
      return 'x86';
    default:
      return null;
  }
}

class UpdateHistoryEntry {
  const UpdateHistoryEntry({required this.version, required this.notes});

  final String version;
  final String notes;
}

class UpdateManifest {
  const UpdateManifest({
    required this.version,
    required this.notes,
    this.build,
    this.publishedAt,
    this.ios,
    this.android,
    this.androidAbis = const <String, UpdateArtifact>{},
    this.history = const <UpdateHistoryEntry>[],
  });

  final String version;
  final int? build;
  final String notes;
  final String? publishedAt;
  final UpdateArtifact? ios;

  /// Android 通用包（旧版扁平 `android` 字段或新格式里的 `universal`）。
  final UpdateArtifact? android;

  /// 按 ABI 拆分的 Android 安装包，键为标准 ABI 名（如 `arm64-v8a`）。
  final Map<String, UpdateArtifact> androidAbis;

  final List<UpdateHistoryEntry> history;

  /// 按当前设备/已安装包的 ABI 选包；没有匹配项时回退到通用包。
  UpdateArtifact? artifactFor(UpdatePlatform platform, {String? abi}) {
    if (platform == UpdatePlatform.ios) return ios;
    final normalized = normalizeAndroidAbi(abi);
    if (normalized != null) {
      final exact = androidAbis[normalized];
      if (exact != null) return exact;
    }
    return android;
  }

  static UpdateManifest parse(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const UpdateException('更新清单格式不对，请稍后再试');
    }
    if (decoded is! Map) {
      throw const UpdateException('更新清单格式不对，请稍后再试');
    }
    final version = normalizeVersionName(
      (decoded['version'] as Object?)?.toString() ?? '',
    );
    if (version.isEmpty) {
      throw const UpdateException('更新清单缺少版本号');
    }
    int? build;
    final rawBuild = decoded['build'];
    if (rawBuild is num) {
      build = rawBuild.toInt();
    } else if (rawBuild is String) {
      build = int.tryParse(rawBuild.trim());
    }
    final notes = (decoded['notes'] as Object?)?.toString().trim() ?? '';
    final rawDate = (decoded['publishedAt'] as Object?)?.toString().trim();
    final publishedAt = (rawDate == null || rawDate.isEmpty) ? null : rawDate;
    final iosRaw = decoded['ios'];
    final androidRaw = decoded['android'];
    final ios = iosRaw == null ? null : UpdateArtifact.fromJson(iosRaw, 'iOS');
    UpdateArtifact? android;
    final androidAbis = <String, UpdateArtifact>{};
    if (androidRaw != null) {
      if (androidRaw is! Map) {
        throw const UpdateException('更新清单里的 Android 安装包信息格式不对');
      }
      if (androidRaw.containsKey('url')) {
        // 旧版扁平格式：单个通用 Android 包。
        android = UpdateArtifact.fromJson(androidRaw, 'Android');
      } else {
        androidRaw.forEach((rawKey, value) {
          final key = rawKey.toString().trim();
          final lower = key.toLowerCase();
          if (lower == 'universal' || lower == 'default') {
            android = UpdateArtifact.fromJson(value, 'Android universal');
            return;
          }
          final abi = normalizeAndroidAbi(key);
          if (abi != null) {
            androidAbis[abi] = UpdateArtifact.fromJson(value, 'Android $abi');
          }
        });
      }
    }
    if (ios == null && android == null && androidAbis.isEmpty) {
      throw const UpdateException('更新清单里没有可用的安装包');
    }
    final history = <UpdateHistoryEntry>[];
    final rawHistory = decoded['history'];
    if (rawHistory is List) {
      for (final item in rawHistory) {
        if (item is! Map) continue;
        final entryVersion = normalizeVersionName(
          (item['version'] as Object?)?.toString() ?? '',
        );
        if (entryVersion.isEmpty) continue;
        history.add(
          UpdateHistoryEntry(
            version: entryVersion,
            notes: (item['notes'] as Object?)?.toString().trim() ?? '',
          ),
        );
      }
    }
    return UpdateManifest(
      version: version,
      build: build,
      notes: notes,
      publishedAt: publishedAt,
      ios: ios,
      android: android,
      androidAbis: Map<String, UpdateArtifact>.unmodifiable(androidAbis),
      history: List<UpdateHistoryEntry>.unmodifiable(history),
    );
  }
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.manifest,
    required this.current,
    required this.newer,
    this.artifact,
  });

  final UpdateManifest manifest;
  final AppVersion current;
  final bool newer;
  final UpdateArtifact? artifact;
}

/// 生成安全、可分享的安装包文件名。
String updateArtifactFileName({
  required UpdateArtifact artifact,
  required UpdatePlatform platform,
  required String version,
}) {
  final extension = platform == UpdatePlatform.ios ? 'ipa' : 'apk';
  var name = artifact.fileName ?? '';
  if (name.isEmpty) {
    final segments = artifact.uri.pathSegments
        .where((segment) => segment.trim().isNotEmpty)
        .toList();
    if (segments.isNotEmpty) {
      try {
        name = Uri.decodeComponent(segments.last);
      } on ArgumentError {
        name = segments.last;
      }
    }
  }
  name = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '').trim();
  if (name.isEmpty) {
    name = '可颂音乐-$version.$extension';
  } else if (!name.toLowerCase().endsWith('.$extension')) {
    name = '$name.$extension';
  }
  return name;
}
