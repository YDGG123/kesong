import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../player/data/platform_adapters.dart';
import '../models/plugin_error.dart';
import '../models/plugin_manifest.dart';
import 'lx_js_shim.dart';

/// 脚本头注释里能识别的作者信息。
class LxScriptMeta {
  const LxScriptMeta({this.name, this.author, this.description, this.version});

  final String? name;
  final String? author;
  final String? description;
  final String? version;
}

/// 从脚本头注释解析 `@name / @author / @description / @version`。
LxScriptMeta parseLxScriptMeta(String code) {
  final head = code.length > 8192 ? code.substring(0, 8192) : code;
  String? field(String key) {
    final pattern = RegExp(
      '^\\s*(?:\\*|/\\*+|//)?\\s*@$key\\s+(.+?)\\s*(?:\\*/)?\\s*\$',
      multiLine: true,
      caseSensitive: false,
    );
    final match = pattern.firstMatch(head);
    if (match == null) return null;
    final value = match.group(1)?.trim();
    if (value == null || value.isEmpty) return null;
    return value;
  }

  return LxScriptMeta(
    name: _clip(field('name'), 64),
    author: _clip(field('author'), 64),
    description: _clip(field('description'), 500),
    version: _normalizeVersion(field('version')),
  );
}

String? _clip(String? value, int maxRunes) {
  if (value == null) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final runes = trimmed.runes;
  if (runes.length <= maxRunes) return trimmed;
  return String.fromCharCodes(runes.take(maxRunes));
}

String? _normalizeVersion(String? raw) {
  if (raw == null) return null;
  final match = RegExp(r'[vV]?(\d+)(?:\.(\d+))?(?:\.(\d+))?').firstMatch(raw);
  if (match == null) return null;
  final major = int.parse(match.group(1)!);
  final minor = int.tryParse(match.group(2) ?? '') ?? 0;
  final patch = int.tryParse(match.group(3) ?? '') ?? 0;
  return '$major.$minor.$patch';
}

/// 洛雪平台 id → 可颂 [MusicSource] id；由 [platformAdapters] 适配表驱动。
final Map<String, String> kLxPlatformToSource =
    Map<String, String>.unmodifiable(<String, String>{
      for (final adapter in platformAdapters.lxAdapters)
        adapter.lxPlatform: adapter.sourceId,
    });

/// 洛雪平台展示名（如 QQ音乐 / 酷狗音乐 / 酷我音乐 / 网易云音乐）。
final Map<String, String> kLxPlatformLabels = Map<String, String>.unmodifiable(
  <String, String>{
    for (final adapter in platformAdapters.lxAdapters)
      adapter.lxPlatform: adapter.lxDisplayName,
  },
);

/// 洛雪平台短名（如 QQ / 酷狗 / 酷我 / 网易云）。
final Map<String, String> kLxPlatformShort = Map<String, String>.unmodifiable(
  <String, String>{
    for (final adapter in platformAdapters.lxAdapters)
      adapter.lxPlatform: adapter.shortName,
  },
);

/// 洛雪平台在可颂内的展示顺序（适配表顺序：QQ / 酷狗 / 酷我 / 网易云）。
final List<String> kLxSupportedPlatforms = List<String>.unmodifiable(
  platformAdapters.lxAdapters.map((adapter) => adapter.lxPlatform),
);

/// 把洛雪音质名映射到可颂三档：1=standard，2=high，3=lossless。
int lxQualityRank(String quality) {
  switch (quality.trim().toLowerCase()) {
    case '128k':
    case 'standard':
      return 1;
    case '320k':
    case 'high':
      return 2;
    case 'flac':
    case 'flac24bit':
    case 'hires':
    case 'atmos':
    case 'atmos_plus':
    case 'master':
    case 'lossless':
      return 3;
    default:
      return 0;
  }
}

String lxTierForRank(int rank) => switch (rank) {
  3 => 'lossless',
  2 => 'high',
  _ => 'standard',
};

/// 探测得到的一个可用洛雪平台源。
class LxPlatformSource {
  const LxPlatformSource({
    required this.platform,
    required this.displayName,
    required this.qualities,
  });

  final String platform;
  final String displayName;

  /// 脚本原始声明的音质名（如 `128k` / `320k` / `flac`）。
  final List<String> qualities;

  String get sourceId => platformAdapters.lxSourceId(platform) ?? platform;

  /// 映射到可颂音质档位（低 → 高，去重）。
  List<String> get tiers {
    final set = <String>{};
    for (final quality in qualities) {
      final rank = lxQualityRank(quality);
      if (rank > 0) set.add(lxTierForRank(rank));
    }
    if (set.isEmpty) {
      // 脚本声明了可颂不认识的音质名：按可颂默认两档兜底，质量选择交给脚本自己处理。
      set.addAll(const <String>['standard', 'high']);
    }
    return const <String>[
      'standard',
      'high',
      'lossless',
    ].where(set.contains).toList(growable: false);
  }

  Map<String, String> get tierOfQuality {
    final out = <String, String>{};
    for (final quality in qualities) {
      final rank = lxQualityRank(quality);
      if (rank > 0) out[quality] = lxTierForRank(rank);
    }
    if (out.isEmpty) {
      for (final quality in qualities) {
        out[quality] = 'high';
      }
    }
    return out;
  }

  /// 按可颂偏好生成候选洛雪音质顺序（同档位只取一个代表音质）：
  List<String> candidatesFor(String preference) {
    final byRank = <int, List<String>>{1: [], 2: [], 3: []};
    var anyKnown = false;
    for (final quality in qualities) {
      final rank = lxQualityRank(quality);
      if (rank > 0) {
        anyKnown = true;
        byRank[rank]!.add(quality);
      }
    }
    if (!anyKnown) return List<String>.of(qualities);
    final prefRank = switch (preference) {
      'lossless' => 3,
      'standard' => 1,
      _ => 2,
    };
    final order = switch (prefRank) {
      3 => const <int>[3, 2, 1],
      1 => const <int>[1, 2],
      _ => const <int>[2, 3, 1],
    };
    // 同一档位只请求一个代表音质：脚本自己会在档内降级，宿主只需在整档失败时再降一档，
    // 避免 flac/flac24bit/hires/atmos... 依次重复消耗脚本预算。
    final out = <String>[];
    for (final rank in order) {
      final list = byRank[rank]!;
      if (list.isEmpty) continue;
      final preferred = switch (rank) {
        1 => '128k',
        2 => '320k',
        3 => 'flac',
        _ => '',
      };
      final rep = list.contains(preferred) ? preferred : list.first;
      if (!out.contains(rep)) out.add(rep);
    }
    if (out.isEmpty && prefRank == 1 && byRank[3]!.isNotEmpty) {
      final list = byRank[3]!;
      out.add(list.contains('flac') ? 'flac' : list.first);
    }
    return out;
  }
}

/// 探测结果。
class LxScriptProbeResult {
  const LxScriptProbeResult({
    required this.meta,
    required this.platforms,
    required this.allPlatformNames,
  });

  final LxScriptMeta meta;
  final List<LxPlatformSource> platforms;

  /// 脚本声明的全部平台名（包含可颂暂不支持的 wy/mg/qs，用于提示）。
  final List<String> allPlatformNames;

  String? get suggestedName {
    final fromMeta = meta.name?.trim();
    if (fromMeta != null && fromMeta.isNotEmpty) return fromMeta;
    return null;
  }
}

/// 由脚本名生成稳定的插件 id（同名脚本重新导入视为更新）。
String lxPluginIdForName(String name) {
  final normalized = name.trim().toLowerCase();
  final digest = sha256.convert(utf8.encode(normalized)).toString();
  return 'lx-${digest.substring(0, 8)}';
}

/// 一个洛雪脚本在宿主里只对应一个来源/解析器，来源 id 直接复用稳定的插件 id。
String lxSourceIdFor(String pluginId) => pluginId;

String lxSourceDisplayName(String scriptName) {
  final trimmed = scriptName.trim();
  return _clipRunes(trimmed.isEmpty ? '洛雪音源' : trimmed, 32)!;
}

String lxSourceShortName(String scriptName) {
  final trimmed = scriptName.trim();
  return _clipRunes(trimmed.isEmpty ? '洛雪' : trimmed, 4)!;
}

String? _clipRunes(String value, int maxRunes) {
  final runes = value.runes;
  if (runes.length <= maxRunes) return value;
  return String.fromCharCodes(runes.take(maxRunes));
}

/// 合成 `plugin.json` 的 JSON（供 LX 落盘与测试断言）。
Map<String, Object?> buildLxManifestJson({
  required String name,
  required String pluginId,
  required String version,
  required List<LxPlatformSource> platforms,
  String? author,
  String? description,
}) {
  return <String, Object?>{
    'plugin': 1,
    'kind': 'lx-script',
    'id': pluginId,
    'name': _clipRunes(name, 64),
    'version': version,
    'main': 'index.js',
    if (author != null && author.trim().isNotEmpty)
      'author': _clipRunes(author.trim(), 64),
    if (description != null && description.trim().isNotEmpty)
      'description': _clipRunes(description.trim(), 500),
    'permissions': <String>['net'],
    'hosts': <String>['*'],
    'sources': <Map<String, Object?>>[
      <String, Object?>{
        'id': lxSourceIdFor(pluginId),
        'name': lxSourceDisplayName(name),
        'shortName': lxSourceShortName(name),
        'requires': <String>['playback.audio@1'],
      },
    ],
  };
}

/// 洛雪脚本在 JS 侧需要的每个平台配置。
List<Map<String, Object?>> buildLxRuntimeConfigSources({
  required String pluginId,
  required List<LxPlatformSource> platforms,
  int timeoutMs = 16000,
  int deadlineMs = 15000,
}) {
  return <Map<String, Object?>>[
    for (final platform in platforms)
      () {
        final adapter = platformAdapters.byLxPlatform(platform.platform);
        return <String, Object?>{
          'platform': platform.platform,
          'id': lxSourceIdFor(pluginId),
          'qualities': platform.tiers,
          'sourceQualities': platform.qualities,
          'foreignSources': <String>[platform.sourceId],
          // 表驱动：由平台适配器告诉 shim 该平台的 musicInfo 公开标识字段。
          'musicInfoIdFields': adapter?.lxIdFields ?? const <String>[],
          'musicInfoTypesHash': adapter?.lxTypesHash ?? false,
          'timeoutMs': timeoutMs,
          'deadlineMs': deadlineMs,
          'candidates': <String, Object?>{
            for (final preference in const <String>[
              'standard',
              'high',
              'lossless',
            ])
              preference: platform.candidatesFor(preference),
          },
          'tierOfQuality': platform.tierOfQuality,
        };
      }(),
  ];
}

PluginException lxError(String code, String message) =>
    PluginException(code, message);

/// 把旧版按平台拆分来源的洛雪清单收敛为「一个脚本一个来源」。
/// 只改内存中的清单模型，不改磁盘上的已安装文件，旧脚本无需重新导入即可继续启动。
PluginManifest normalizeLxScriptManifest(PluginManifest manifest) {
  if (!manifest.isLxScript) return manifest;
  final sourceId = lxSourceIdFor(manifest.id);
  if (manifest.sources.length == 1 && manifest.sources.single.id == sourceId) {
    return manifest;
  }
  final requires = <String>{};
  for (final source in manifest.sources) {
    requires.addAll(source.requires);
  }
  if (requires.isEmpty) requires.add('playback.audio@1');
  return manifest.copyWithSources(<PluginSourceDecl>[
    PluginSourceDecl(
      id: sourceId,
      name: lxSourceDisplayName(manifest.name),
      shortName: lxSourceShortName(manifest.name),
      requires: List<String>.unmodifiable(requires),
    ),
  ]);
}

/// 把已安装的洛雪入口脚本按当前宿主的配置重新包装：
String? rebuildLxRuntimeCodeForCurrentHost(
  String storedCode, {
  required String pluginId,
}) {
  if (!storedCode.startsWith(kLxRuntimeConfigPrefix)) return null;
  final firstLineEnd = storedCode.indexOf('\n');
  if (firstLineEnd <= kLxRuntimeConfigPrefix.length) return null;
  var configJson = storedCode
      .substring(kLxRuntimeConfigPrefix.length, firstLineEnd)
      .trim();
  if (configJson.endsWith(';')) {
    configJson = configJson.substring(0, configJson.length - 1);
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(configJson);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final rawSources = decoded['sources'];
  if (rawSources is! List) return null;
  final platforms = <LxPlatformSource>[];
  for (final raw in rawSources) {
    if (raw is! Map) continue;
    final platform = raw['platform'];
    if (platform is! String || platform.isEmpty) continue;
    final qualities = <String>[];
    final tierMap = raw['tierOfQuality'];
    if (tierMap is Map) {
      for (final key in tierMap.keys) {
        final quality = key.toString().trim();
        if (quality.isNotEmpty && !qualities.contains(quality)) {
          qualities.add(quality);
        }
      }
    }
    if (qualities.isEmpty) {
      final candidates = raw['candidates'];
      if (candidates is Map) {
        for (final list in candidates.values) {
          if (list is! List) continue;
          for (final item in list) {
            final quality = item.toString().trim();
            if (quality.isNotEmpty && !qualities.contains(quality)) {
              qualities.add(quality);
            }
          }
        }
      }
    }
    if (qualities.isEmpty) continue;
    platforms.add(
      LxPlatformSource(
        platform: platform,
        displayName: platform,
        qualities: qualities,
      ),
    );
  }
  if (platforms.isEmpty) return null;
  final scriptStartMarker = storedCode.indexOf(kLxRuntimeModuleStart);
  if (scriptStartMarker < 0) return null;
  final scriptStart = scriptStartMarker + kLxRuntimeModuleStart.length;
  var scriptEnd = storedCode.lastIndexOf(kLxRuntimeActivateSuffix);
  if (scriptEnd < 0) {
    scriptEnd = storedCode.lastIndexOf(
      '\n;globalThis.module.exports.activate = function (host) {',
    );
  }
  if (scriptEnd <= scriptStart) return null;
  var scriptCode = storedCode.substring(scriptStart, scriptEnd);
  while (scriptCode.endsWith('\n') || scriptCode.endsWith('\r')) {
    scriptCode = scriptCode.substring(0, scriptCode.length - 1);
  }
  if (scriptCode.trim().isEmpty) return null;
  return buildLxRuntimeCode(
    scriptCode: scriptCode,
    configSources: buildLxRuntimeConfigSources(
      pluginId: pluginId,
      platforms: platforms,
    ),
  );
}
