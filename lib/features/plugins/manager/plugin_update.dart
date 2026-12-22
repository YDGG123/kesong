import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/artifacts/artifact_downloader.dart';
import '../../../core/storage/key_value_store.dart';
import '../models/plugin_error.dart';
import '../models/plugin_manifest.dart';
import 'plugin_source_index.dart';

/// updateURL 检查结果缓存的 KV 键。
const String kPluginUpdateChecksKey = 'kesong.plugins.update_checks.v1';

final RegExp _kUpdateVersionPattern = RegExp(r'^\d+\.\d+\.\d+$');
final RegExp _kUpdateSha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');

class PluginUpdateException implements Exception {
  const PluginUpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// `updateURL` 返回的更新信息：`{ version, url, sha256, mirrors? }`。
class PluginUpdateInfo {
  const PluginUpdateInfo({
    required this.version,
    required this.url,
    required this.sha256,
    this.mirrors = const <String>[],
  });

  final String version;
  final String url;
  final String sha256;
  final List<String> mirrors;

  List<String> get downloadUrls => <String>[url, ...mirrors];

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': version,
    'url': url,
    'sha256': sha256,
    if (mirrors.isNotEmpty) 'mirrors': mirrors,
  };

  static PluginUpdateInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    try {
      return parsePluginUpdateInfo(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }
}

/// 严格解析 `updateURL` JSON；不合法抛 [PluginUpdateException]。
PluginUpdateInfo parsePluginUpdateInfo(
  Map<String, dynamic> raw, {
  bool allowHttp = false,
}) {
  final version = raw['version'];
  if (version is! String || !_kUpdateVersionPattern.hasMatch(version.trim())) {
    throw const PluginUpdateException('更新信息里的 version 不合法');
  }
  String requireUrl(Object? value, String field) {
    if (value is! String || value.trim().isEmpty) {
      throw PluginUpdateException('更新信息缺少 $field');
    }
    final uri = Uri.tryParse(value.trim());
    final okScheme =
        uri != null &&
        (uri.scheme == 'https' ||
            (allowHttp && uri.scheme == 'http' && uri.host.isNotEmpty));
    if (uri == null || !okScheme || uri.host.isEmpty || uri.hasFragment) {
      throw PluginUpdateException(
        allowHttp
            ? '更新信息里的 $field 仅支持 http(s):// 链接'
            : '更新信息里的 $field 仅支持 https:// 链接',
      );
    }
    return uri.toString();
  }

  final url = requireUrl(raw['url'], 'url');
  final sha256 = raw['sha256'];
  if (sha256 is! String || !_kUpdateSha256Pattern.hasMatch(sha256.trim())) {
    throw const PluginUpdateException('更新信息里的 sha256 需为 64 位十六进制');
  }
  final rawMirrors = raw['mirrors'];
  final mirrors = <String>[];
  if (rawMirrors != null) {
    if (rawMirrors is! List) {
      throw const PluginUpdateException('更新信息里的 mirrors 必须是数组');
    }
    if (rawMirrors.length > 5) {
      throw const PluginUpdateException('更新信息里的 mirrors 最多 5 个');
    }
    for (var i = 0; i < rawMirrors.length; i++) {
      mirrors.add(requireUrl(rawMirrors[i], 'mirrors[$i]'));
    }
  }
  return PluginUpdateInfo(
    version: version.trim(),
    url: url,
    sha256: sha256.trim().toLowerCase(),
    mirrors: List<String>.unmodifiable(mirrors),
  );
}

class PluginUpdateCheckRecord {
  const PluginUpdateCheckRecord({
    required this.lastCheckedAt,
    this.latest,
    this.lastError,
  });

  final int lastCheckedAt;
  final PluginUpdateInfo? latest;
  final String? lastError;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'lastCheckedAt': lastCheckedAt,
    if (latest != null) 'latest': latest!.toJson(),
    if (lastError != null) 'lastError': lastError,
  };

  static PluginUpdateCheckRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final at = raw['lastCheckedAt'];
    if (at is! num) return null;
    return PluginUpdateCheckRecord(
      lastCheckedAt: at.toInt(),
      latest: PluginUpdateInfo.fromJson(raw['latest']),
      lastError: raw['lastError'] is String ? raw['lastError'] as String : null,
    );
  }
}

class PluginUpdateCheckOutcome {
  const PluginUpdateCheckOutcome({
    required this.pluginId,
    required this.checkedAt,
    required this.currentVersion,
    required this.throttled,
    this.latest,
    this.error,
    this.nextAllowedAt,
  });

  final String pluginId;
  final int checkedAt;
  final String currentVersion;

  /// 距上次请求不足 1 小时，本次未发起网络请求，返回缓存结果。
  final bool throttled;
  final PluginUpdateInfo? latest;
  final String? error;
  final int? nextAllowedAt;

  bool get hasUpdate {
    final info = latest;
    return info != null &&
        comparePluginVersions(info.version, currentVersion) > 0;
  }
}

/// `updateURL` 检查器：每插件每小时最多请求一次，结果落 KV。
class PluginUpdateChecker {
  PluginUpdateChecker({
    required this.store,
    required this.downloader,
    int Function()? nowMs,
    this.interval = const Duration(hours: 1),
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final KeyValueStore store;
  final ArtifactDownloader downloader;
  final int Function() _nowMs;
  final Duration interval;

  Future<Map<String, PluginUpdateCheckRecord>> _load() async {
    final raw = await store.getString(kPluginUpdateChecksKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String, PluginUpdateCheckRecord>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, PluginUpdateCheckRecord>{};
      final out = <String, PluginUpdateCheckRecord>{};
      decoded.forEach((key, value) {
        final record = PluginUpdateCheckRecord.fromJson(value);
        if (record != null) out[key.toString()] = record;
      });
      return out;
    } on FormatException {
      return <String, PluginUpdateCheckRecord>{};
    }
  }

  Future<void> _save(Map<String, PluginUpdateCheckRecord> records) async {
    await store.setString(
      kPluginUpdateChecksKey,
      jsonEncode(records.map((key, value) => MapEntry(key, value.toJson()))),
    );
  }

  Future<PluginUpdateCheckRecord?> cached(String pluginId) async {
    return (await _load())[pluginId];
  }

  Future<PluginUpdateCheckOutcome> check({
    required String pluginId,
    required String updateUrl,
    required String currentVersion,
    bool allowHttp = false,
  }) async {
    final now = _nowMs();
    final records = await _load();
    final existing = records[pluginId];
    final intervalMs = interval.inMilliseconds;
    if (existing != null && now - existing.lastCheckedAt < intervalMs) {
      return PluginUpdateCheckOutcome(
        pluginId: pluginId,
        checkedAt: existing.lastCheckedAt,
        currentVersion: currentVersion,
        throttled: true,
        latest: existing.latest,
        error: existing.lastError,
        nextAllowedAt: existing.lastCheckedAt + intervalMs,
      );
    }

    PluginUpdateInfo? latest;
    String? error;
    try {
      final uri = Uri.parse(updateUrl);
      bool allowScheme(Uri uri) =>
          uri.scheme == 'https' ||
          (allowHttp && uri.scheme == 'http' && uri.host.isNotEmpty);
      if (!allowScheme(uri) || uri.host.isEmpty) {
        throw const PluginUpdateException('更新地址仅支持 https:// 链接');
      }
      final text = await downloader.fetchText(
        uri,
        maxBytes: 64 * 1024,
        allowUri: allowScheme,
      );
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const PluginUpdateException('更新信息顶层必须是对象');
      }
      latest = parsePluginUpdateInfo(
        Map<String, dynamic>.from(decoded),
        allowHttp: allowHttp,
      );
    } on ArtifactDownloadException catch (e) {
      error = '检查更新失败：${e.message}';
    } on PluginUpdateException catch (e) {
      error = e.message;
    } on FormatException {
      error = '更新信息不是合法的 JSON';
    } catch (_) {
      error = '检查更新失败，请稍后重试';
    }

    final record = PluginUpdateCheckRecord(
      lastCheckedAt: now,
      latest: latest ?? existing?.latest,
      lastError: error,
    );
    records[pluginId] = record;
    await _save(records);
    return PluginUpdateCheckOutcome(
      pluginId: pluginId,
      checkedAt: now,
      currentVersion: currentVersion,
      throttled: false,
      latest: record.latest,
      error: error,
      nextAllowedAt: now + intervalMs,
    );
  }
}

final pluginAllowInsecureDownloadsProvider = Provider<bool>(
  (ref) => kDebugMode,
);

final pluginUpdateCheckerProvider = Provider<PluginUpdateChecker>((ref) {
  return PluginUpdateChecker(
    store: ref.read(keyValueStoreProvider),
    downloader: ref.read(pluginArtifactDownloaderProvider),
  );
});

/// 下载插件包并校验来源附带的 `sha256`（= zip 的 packageSha256）。
class PluginPackageDownloader {
  PluginPackageDownloader({required this.downloader});

  final ArtifactDownloader downloader;

  Future<DownloadedArtifact> downloadVerified({
    required String pluginId,
    required List<String> urls,
    required String expectedSha256,
    required ArtifactProgressCallback onProgress,
    required bool Function() isCancelled,
    bool allowHttp = false,
  }) async {
    final expected = expectedSha256.trim().toLowerCase();
    if (urls.isEmpty) {
      throw const PluginException('network', '没有可用的插件下载地址');
    }
    Object? lastError;
    for (var i = 0; i < urls.length; i++) {
      if (isCancelled()) throw const ArtifactCancelled();
      final uri = Uri.tryParse(urls[i]);
      bool allowScheme(Uri uri) =>
          uri.scheme == 'https' ||
          (allowHttp && uri.scheme == 'http' && uri.host.isNotEmpty);
      if (uri == null || !allowScheme(uri) || uri.host.isEmpty) {
        lastError = const ArtifactDownloadException('下载地址仅支持 HTTPS');
        continue;
      }
      final target = File(await _tempFilePath(pluginId, i));
      try {
        final result = await downloader.download(
          uri,
          target,
          onProgress: onProgress,
          isCancelled: isCancelled,
          allowUri: allowScheme,
        );
        if (result.sha256Hex != expected) {
          await _deleteQuietly(target);
          lastError = const PluginException(
            'digest-mismatch',
            '插件包校验失败：SHA-256 与来源不一致',
          );
          continue;
        }
        return result;
      } on ArtifactCancelled {
        await _deleteQuietly(target);
        rethrow;
      } on ArtifactDownloadException catch (e) {
        await _deleteQuietly(target);
        lastError = PluginException('network', '下载插件包失败：${e.message}');
      }
    }
    if (lastError is PluginException) throw lastError;
    throw PluginException('network', '下载插件包失败：${lastError ?? '请稍后重试'}');
  }

  Future<DownloadedArtifact> downloadFromUrl(
    String rawUrl, {
    required ArtifactProgressCallback onProgress,
    required bool Function() isCancelled,
    bool allowHttp = false,
  }) async {
    final uri = Uri.tryParse(rawUrl.trim());
    bool allowScheme(Uri uri) =>
        uri.scheme == 'https' ||
        (allowHttp && uri.scheme == 'http' && uri.host.isNotEmpty);
    if (uri == null || !allowScheme(uri) || uri.host.isEmpty) {
      throw PluginException(
        'network',
        allowHttp ? '下载地址需以 http(s):// 开头' : '下载地址仅支持 https:// 链接',
      );
    }
    final target = File(await _tempFilePath('url', 0));
    try {
      return await downloader.download(
        uri,
        target,
        onProgress: onProgress,
        isCancelled: isCancelled,
        allowUri: allowScheme,
      );
    } on ArtifactCancelled {
      await _deleteQuietly(target);
      rethrow;
    } on ArtifactDownloadException catch (e) {
      await _deleteQuietly(target);
      throw PluginException('network', '下载插件包失败：${e.message}');
    }
  }

  Future<String> _tempFilePath(String pluginId, int index) async {
    final safe = pluginId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final dir = Directory(
      '${Directory.systemTemp.path}/kesong-plugin-downloads',
    );
    await dir.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return '${dir.path}/$safe-$index-$stamp.mplugin';
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

final pluginPackageDownloaderProvider = Provider<PluginPackageDownloader>((
  ref,
) {
  return PluginPackageDownloader(
    downloader: ref.read(pluginArtifactDownloaderProvider),
  );
});
