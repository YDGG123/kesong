import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/artifacts/artifact_downloader.dart';
import '../../../core/storage/key_value_store.dart';
import '../models/plugin_manifest.dart';

/// 插件源配置在 KV 里的键（§11）。
const String kPluginSourcesKey = 'kesong.plugins.sources.v1';

/// 最近一次成功拉取的插件源索引缓存（离线/重启后仍可展示，减少请求）。
const String kPluginSourceIndexesKey = 'kesong.plugins.source_indexes.v1';

/// 插件源索引最大条目数与字段长度（防止超大/畸形 JSON）。
abstract final class PluginSourceLimits {
  static const int maxPlugins = 200;
  static const int maxMirrors = 5;
  static const int maxTextLength = 40;
}

final RegExp _kPluginIdPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,31}$');
final RegExp _kVersionPattern = RegExp(r'^\d+\.\d+\.\d+$');
final RegExp _kSha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');

final pluginArtifactDownloaderProvider = Provider<ArtifactDownloader>(
  (ref) => ArtifactDownloader(),
);

class PluginSourceException implements Exception {
  const PluginSourceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 插件源 JSON 里的一个插件版本条目。
///
/// 来源 JSON 契约（M-B 冻结）：
/// ```json
/// {
///   "schema": 1,
///   "name": "可选源名称",
///   "plugins": [
///     {
///       "id": "hello-music",
///       "version": "1.0.1",
///       "url": "https://example.com/hello-music-1.0.1.mplugin",
///       "sha256": "<zip 的 packageSha256，64 位 hex>",
///       "mirrors": ["https://mirror.example.com/hello-music-1.0.1.mplugin"],
///       "name": "可选展示名",
///       "author": "可选作者",
///       "description": "可选简介"
///     }
///   ]
/// }
/// ```
class PluginSourceEntry {
  const PluginSourceEntry({
    required this.id,
    required this.version,
    required this.url,
    required this.sha256,
    this.mirrors = const <String>[],
    this.name,
    this.author,
    this.description,
  });

  final String id;
  final String version;
  final String url;
  final String sha256;
  final List<String> mirrors;
  final String? name;
  final String? author;
  final String? description;

  List<String> get downloadUrls => <String>[url, ...mirrors];

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'version': version,
    'url': url,
    'sha256': sha256,
    if (mirrors.isNotEmpty) 'mirrors': mirrors,
    if (name != null) 'name': name,
    if (author != null) 'author': author,
    if (description != null) 'description': description,
  };
}

/// 解析后的插件源索引。同一 id 多个版本时保留最高版本。
class PluginSourceIndex {
  const PluginSourceIndex({
    required this.sourceUrl,
    required this.plugins,
    this.name,
  });

  final String sourceUrl;
  final String? name;

  /// 按 id 去重后的最高版本条目。
  final Map<String, PluginSourceEntry> plugins;

  PluginSourceEntry? entryFor(String pluginId) => plugins[pluginId];

  String encodeForCache() => jsonEncode(<String, dynamic>{
    'schema': 1,
    if (name != null) 'name': name,
    'plugins': plugins.values.map((entry) => entry.toJson()).toList(),
  });
}

/// 解析插件源 JSON；任何字段不合法都抛 [PluginSourceException]（带可读原因）。
PluginSourceIndex parsePluginSourceIndex(
  String rawText, {
  required String sourceUrl,
  bool allowHttp = false,
}) {
  Object? decoded;
  try {
    var text = rawText;
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    decoded = jsonDecode(text);
  } on FormatException {
    throw const PluginSourceException('插件源不是合法的 JSON');
  }
  if (decoded is! Map) {
    throw const PluginSourceException('插件源顶层必须是对象');
  }
  final schema = decoded['schema'];
  if (schema != null && schema != 1) {
    throw PluginSourceException('不支持的插件源 schema：$schema（当前支持 1）');
  }
  final rawName = decoded['name'];
  String? name;
  if (rawName != null) {
    if (rawName is! String ||
        rawName.trim().isEmpty ||
        rawName.runes.length > PluginSourceLimits.maxTextLength) {
      throw const PluginSourceException('插件源名称不合法');
    }
    name = rawName.trim();
  }
  final rawPlugins = decoded['plugins'];
  if (rawPlugins is! List) {
    throw const PluginSourceException('插件源缺少 plugins 数组');
  }
  if (rawPlugins.length > PluginSourceLimits.maxPlugins) {
    throw const PluginSourceException('插件源条目超过 200 个上限');
  }
  final byId = <String, PluginSourceEntry>{};
  for (var i = 0; i < rawPlugins.length; i++) {
    final entry = _parseEntry(rawPlugins[i], index: i, allowHttp: allowHttp);
    final existing = byId[entry.id];
    if (existing == null) {
      byId[entry.id] = entry;
      continue;
    }
    final cmp = comparePluginVersions(entry.version, existing.version);
    if (cmp == 0) {
      throw PluginSourceException('插件源里 ${entry.id} 重复出现相同版本 ${entry.version}');
    }
    if (cmp > 0) byId[entry.id] = entry;
  }
  return PluginSourceIndex(sourceUrl: sourceUrl, name: name, plugins: byId);
}

PluginSourceEntry _parseEntry(
  Object? raw, {
  required int index,
  required bool allowHttp,
}) {
  final scope = 'plugins[$index]';
  if (raw is! Map) {
    throw PluginSourceException('$scope 必须是对象');
  }
  final id = _requireString(raw, 'id', scope);
  if (!_kPluginIdPattern.hasMatch(id)) {
    throw PluginSourceException('$scope.id 不合法：$id');
  }
  final version = _requireString(raw, 'version', scope);
  if (!_kVersionPattern.hasMatch(version)) {
    throw PluginSourceException('$scope.version 不合法：$version（需为 x.y.z）');
  }
  final url = _requireUrl(raw, 'url', scope, allowHttp: allowHttp);
  final sha256 = _requireString(raw, 'sha256', scope).toLowerCase();
  if (!_kSha256Pattern.hasMatch(sha256)) {
    throw PluginSourceException('$scope.sha256 需为 64 位十六进制');
  }
  final rawMirrors = raw['mirrors'];
  final mirrors = <String>[];
  if (rawMirrors != null) {
    if (rawMirrors is! List) {
      throw PluginSourceException('$scope.mirrors 必须是字符串数组');
    }
    if (rawMirrors.length > PluginSourceLimits.maxMirrors) {
      throw PluginSourceException('$scope.mirrors 最多 5 个');
    }
    for (var m = 0; m < rawMirrors.length; m++) {
      final mirror = rawMirrors[m];
      if (mirror is! String || mirror.trim().isEmpty) {
        throw PluginSourceException('$scope.mirrors[$m] 必须是字符串');
      }
      mirrors.add(
        _validateUrl(mirror.trim(), '$scope.mirrors[$m]', allowHttp: allowHttp),
      );
    }
  }
  String? optionalText(String key) {
    final value = raw[key];
    if (value == null) return null;
    if (value is! String || value.runes.length > 500) {
      throw PluginSourceException('$scope.$key 必须是字符串且不超过 500 字');
    }
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  return PluginSourceEntry(
    id: id,
    version: version,
    url: url,
    sha256: sha256,
    mirrors: List<String>.unmodifiable(mirrors),
    name: optionalText('name'),
    author: optionalText('author'),
    description: optionalText('description'),
  );
}

String _requireString(Map raw, String key, String scope) {
  final value = raw[key];
  if (value is! String || value.trim().isEmpty) {
    throw PluginSourceException('$scope 缺少必填字段：$key');
  }
  return value.trim();
}

String _requireUrl(
  Map raw,
  String key,
  String scope, {
  required bool allowHttp,
}) {
  final value = _requireString(raw, key, scope);
  return _validateUrl(value, '$scope.$key', allowHttp: allowHttp);
}

String _validateUrl(String value, String field, {required bool allowHttp}) {
  final uri = Uri.tryParse(value);
  final okScheme =
      uri != null &&
      (uri.scheme == 'https' ||
          (allowHttp && uri.scheme == 'http' && uri.host.isNotEmpty));
  if (uri == null || !okScheme || uri.host.isEmpty || uri.hasFragment) {
    throw PluginSourceException(
      allowHttp ? '$field 仅支持 http(s):// 链接' : '$field 仅支持 https:// 链接',
    );
  }
  return uri.toString();
}

/// 用户添加/持久化的插件源配置（KV `kesong.plugins.sources.v1`）。
class PluginSourceConfig {
  const PluginSourceConfig({
    required this.url,
    this.name,
    required this.addedAt,
    this.lastFetchedAt,
    this.lastError,
  });

  final String url;
  final String? name;
  final int addedAt;
  final int? lastFetchedAt;
  final String? lastError;

  PluginSourceConfig copyWith({
    String? name,
    int? lastFetchedAt,
    Object? lastError = _unset,
  }) {
    return PluginSourceConfig(
      url: url,
      name: name ?? this.name,
      addedAt: addedAt,
      lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
      lastError: identical(lastError, _unset)
          ? this.lastError
          : lastError as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'url': url,
    if (name != null) 'name': name,
    'addedAt': addedAt,
    if (lastFetchedAt != null) 'lastFetchedAt': lastFetchedAt,
    if (lastError != null) 'lastError': lastError,
  };

  static PluginSourceConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url'];
    if (url is! String || url.isEmpty) return null;
    return PluginSourceConfig(
      url: url,
      name: raw['name'] is String ? raw['name'] as String : null,
      addedAt: raw['addedAt'] is num ? (raw['addedAt'] as num).toInt() : 0,
      lastFetchedAt: raw['lastFetchedAt'] is num
          ? (raw['lastFetchedAt'] as num).toInt()
          : null,
      lastError: raw['lastError'] is String ? raw['lastError'] as String : null,
    );
  }

  static const Object _unset = Object();
}

/// 校验并规范化用户输入的插件源地址（只接受 HTTPS）。
Uri parsePluginSourceUrl(String raw, {bool allowHttp = false}) {
  final trimmed = raw.trim();
  final uri = Uri.tryParse(trimmed);
  final okScheme =
      uri != null &&
      (uri.scheme == 'https' ||
          (allowHttp && uri.scheme == 'http' && uri.host.isNotEmpty));
  if (uri == null || !okScheme || uri.host.isEmpty || uri.hasFragment) {
    throw PluginSourceException(
      allowHttp ? '插件源地址需以 https:// 开头' : '插件源地址仅支持 https:// 链接',
    );
  }
  return uri;
}

/// KV 读写插件源配置。
class PluginSourceStore {
  PluginSourceStore({required this.store, int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final KeyValueStore store;
  final int Function() _nowMs;

  Future<List<PluginSourceConfig>> load() async {
    final raw = await store.getString(kPluginSourcesKey);
    if (raw == null || raw.trim().isEmpty) return <PluginSourceConfig>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <PluginSourceConfig>[];
      final seen = <String>{};
      final result = <PluginSourceConfig>[];
      for (final item in decoded) {
        final config = PluginSourceConfig.fromJson(item);
        if (config != null && seen.add(config.url)) result.add(config);
      }
      return result;
    } on FormatException {
      return <PluginSourceConfig>[];
    }
  }

  Future<void> save(List<PluginSourceConfig> sources) async {
    await store.setString(
      kPluginSourcesKey,
      jsonEncode(sources.map((s) => s.toJson()).toList(growable: false)),
    );
  }

  Future<List<PluginSourceConfig>> add(
    String rawUrl, {
    String? name,
    bool allowHttp = false,
  }) async {
    final uri = parsePluginSourceUrl(rawUrl, allowHttp: allowHttp);
    final normalized = uri.toString();
    final sources = await load();
    if (sources.any((s) => s.url == normalized)) {
      throw const PluginSourceException('这个插件源已经添加过了');
    }
    final trimmedName = name?.trim();
    final next = <PluginSourceConfig>[
      ...sources,
      PluginSourceConfig(
        url: normalized,
        name: trimmedName == null || trimmedName.isEmpty ? null : trimmedName,
        addedAt: _nowMs(),
      ),
    ];
    await save(next);
    return next;
  }

  Future<List<PluginSourceConfig>> remove(String url) async {
    final sources = await load();
    final next = sources.where((s) => s.url != url).toList();
    await save(next);
    return next;
  }

  Future<List<PluginSourceConfig>> markFetch(
    String url, {
    String? sourceName,
    required int fetchedAt,
    String? error,
  }) async {
    final sources = await load();
    final next = <PluginSourceConfig>[];
    for (final source in sources) {
      if (source.url != url) {
        next.add(source);
        continue;
      }
      next.add(
        source.copyWith(
          name: sourceName ?? source.name,
          lastFetchedAt: fetchedAt,
          lastError: error,
        ),
      );
    }
    await save(next);
    return next;
  }

  Future<Map<String, PluginSourceIndex>> loadIndexes() async {
    final raw = await store.getString(kPluginSourceIndexesKey);
    if (raw == null || raw.trim().isEmpty) {
      return <String, PluginSourceIndex>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, PluginSourceIndex>{};
      final out = <String, PluginSourceIndex>{};
      decoded.forEach((key, value) {
        if (value is! String) return;
        try {
          out[key.toString()] = parsePluginSourceIndex(
            value,
            sourceUrl: key.toString(),
          );
        } catch (_) {
          // 缓存损坏时忽略该源，下次刷新会重新拉取。
        }
      });
      return out;
    } on FormatException {
      return <String, PluginSourceIndex>{};
    }
  }

  Future<void> saveIndexes(Map<String, PluginSourceIndex> indexes) async {
    await store.setString(
      kPluginSourceIndexesKey,
      jsonEncode(
        indexes.map((key, value) => MapEntry(key, value.encodeForCache())),
      ),
    );
  }
}

final pluginClockProvider = Provider<int Function()>((ref) {
  return () => DateTime.now().millisecondsSinceEpoch;
});

final pluginSourceStoreProvider = Provider<PluginSourceStore>((ref) {
  return PluginSourceStore(
    store: ref.read(keyValueStoreProvider),
    nowMs: ref.read(pluginClockProvider),
  );
});
