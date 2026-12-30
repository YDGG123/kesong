import '../../../core/app_info.dart';
import 'plugin_error.dart';

/// 普通第三方 / 官方插件。
const String kPluginKind = 'plugin';

/// 洛雪（LX Music）兼容音源脚本：只能走专用导入入口，网络策略单独处理。
const String kLxScriptKind = 'lx-script';

/// 当前阶段宿主支持的能力集合（M-A）。
const Set<String> kHostCapabilitiesMa = <String>{
  'search@1',
  'songs@1',
  'playback.audio@1',
  'lyrics@1',
};

/// M-B 起追加的能力（M-A 清单引用会被拒）。
const Set<String> kHostCapabilitiesMb = <String>{'auth@1'};

/// 音效 V1.1 起追加的宿主数据扩展能力（只读数据，不代表可执行来源）。
const String kHostCapabilityPlaybackEffectsV1 = 'playback.effects@1';

/// 全部已知能力（用于把「未知能力」和「以后才支持的能力」区分开提示）。
const Set<String> kKnownHostCapabilities = <String>{
  'search@1',
  'songs@1',
  'playback.audio@1',
  'lyrics@1',
  'auth@1',
  'library@1',
  'recommendations@1',
  'mutations@1',
  'comments@1',
  kHostCapabilityPlaybackEffectsV1,
};

/// 已知权限（M-B 起全部开放）。
const Set<String> kKnownPermissions = <String>{
  'net',
  'storage',
  'secrets',
  'ui.web',
};

/// M-A 阶段允许的权限。
const Set<String> kAllowedPermissionsMa = <String>{'net', 'storage'};

/// M-B 阶段宿主支持的能力集合（含 auth@1）。
const Set<String> kHostCapabilitiesMab = <String>{
  ...kHostCapabilitiesMa,
  ...kHostCapabilitiesMb,
};

/// M-C 起追加的能力（云端资料库、推荐、写入）。
const Set<String> kHostCapabilitiesMc = <String>{
  'library@1',
  'recommendations@1',
  'mutations@1',
  'comments@1',
};

/// 音效 V1.1 起宿主支持的数据扩展能力。
const Set<String> kHostCapabilitiesV11 = <String>{
  kHostCapabilityPlaybackEffectsV1,
};

/// 当前宿主支持的全部能力。
const Set<String> kHostCapabilitiesAll = <String>{
  ...kHostCapabilitiesMa,
  ...kHostCapabilitiesMb,
  ...kHostCapabilitiesMc,
  ...kHostCapabilitiesV11,
};

/// M-B 阶段允许的权限（全部四项）。
const Set<String> kAllowedPermissionsMab = kKnownPermissions;

/// 保留来源 id：M-C 之前只有内置源可以使用。
const Set<String> kReservedSourceIds = <String>{
  'kugou',
  'qq',
  'kuwo',
  'vkeys',
  'qqbackup',
  'haitang',
  'jbsou',
  'buguyy',
  'mitu',
  'netease',
};

final RegExp _kPluginIdPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,31}$');
final RegExp _kVersionPattern = RegExp(r'^\d+\.\d+\.\d+$');
final RegExp _kColorPattern = RegExp(r'^#[0-9a-fA-F]{6}$');
final RegExp _kSecretSlotPattern = RegExp(r'^[a-z][a-z0-9_-]{0,31}$');
final RegExp _kHostPattern = RegExp(
  r'^(\*|(\*\.)?[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*)$',
);
final RegExp _kHostConditionPattern = RegExp(
  r'^(>=|<=|>|<|=)?\s*([0-9]+\.[0-9]+\.[0-9]+|\*)$',
);

/// `plugin.json` 里声明的平台源。
class PluginSourceDecl {
  const PluginSourceDecl({
    required this.id,
    required this.name,
    required this.shortName,
    required this.requires,
    this.colorRgb,
    this.enableNotice,
  });

  final String id;
  final String name;
  final String shortName;

  /// `requires` 能力 key 列表（非空）。
  final List<String> requires;

  /// `#RRGGBB` 解析出的 0xRRGGBB；未声明为 null。
  final int? colorRgb;
  final String? enableNotice;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'shortName': shortName,
    'requires': requires,
    if (colorRgb != null)
      'color': '#${colorRgb!.toRadixString(16).padLeft(6, '0').toUpperCase()}',
    if (enableNotice != null) 'enableNotice': enableNotice,
  };
}

/// 校验通过的插件清单（§4.2）。
class PluginManifest {
  const PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.main,
    required this.sources,
    required this.permissions,
    required this.hosts,
    this.capabilities = const <String>[],
    this.effectsDataPath,
    this.hostRange,
    this.author,
    this.description,
    this.homepage,
    this.repository,
    this.bugs,
    this.updateURL,
    this.locales,
    this.secrets = const <String>[],
    this.kind = kPluginKind,
  });

  final String id;
  final String name;

  /// 严格 `x.y.z`。
  final String version;

  /// 相对插件根目录的入口脚本路径（`/` 分隔、以 `.js` 结尾、不含 `..`）。
  final String? main;

  /// 顶层声明的宿主级能力（如 `playback.effects@1`）；来源能力仍写在 `sources[].requires`。
  final List<String> capabilities;

  /// `playback.effects@1` 数据文件相对路径（仅声明了该能力时非空）。
  final String? effectsDataPath;

  /// 原样保留的 host 范围表达式；省略为 null（不限制）。
  final String? hostRange;

  final String? author;
  final String? description;
  final String? homepage;
  final String? repository;
  final String? bugs;
  final String? updateURL;
  final String? locales;

  final List<String> permissions;
  final List<String> hosts;
  final List<String> secrets;
  final List<PluginSourceDecl> sources;

  /// 插件类型：普通插件 [kPluginKind] / 洛雪兼容脚本 [kLxScriptKind]。
  final String kind;

  bool get isLxScript => kind == kLxScriptKind;

  bool get hasPlaybackEffectsCapability =>
      capabilities.contains(kHostCapabilityPlaybackEffectsV1);

  /// 纯音效数据插件：没有入口脚本与来源，只读提供音效数据。
  bool get isPureEffectsDataPlugin =>
      hasPlaybackEffectsCapability && sources.isEmpty;

  Iterable<String> get allSourceIds =>
      sources.map((source) => source.id).toList(growable: false);

  /// 保留全部清单信息，仅替换来源声明（供旧洛雪脚本内存迁移使用）。
  PluginManifest copyWithSources(List<PluginSourceDecl> nextSources) {
    return PluginManifest(
      id: id,
      name: name,
      version: version,
      main: main,
      capabilities: capabilities,
      effectsDataPath: effectsDataPath,
      hostRange: hostRange,
      author: author,
      description: description,
      homepage: homepage,
      repository: repository,
      bugs: bugs,
      updateURL: updateURL,
      locales: locales,
      permissions: permissions,
      hosts: hosts,
      secrets: secrets,
      sources: List<PluginSourceDecl>.unmodifiable(nextSources),
      kind: kind,
    );
  }

  bool hasPermission(String permission) => permissions.contains(permission);

  /// hosts 白名单匹配：`*`、`*.example.com`（含自身与子域）、精确域名。
  bool hostAllowed(String host) {
    final target = host.trim().toLowerCase();
    if (target.isEmpty) return false;
    for (final pattern in hosts) {
      final p = pattern.toLowerCase();
      if (p == '*') return true;
      if (p.startsWith('*.')) {
        final suffix = p.substring(2);
        if (target == suffix || target.endsWith('.$suffix')) return true;
      } else if (target == p) {
        return true;
      }
    }
    return false;
  }

  /// 解析并校验清单；任何不合规都抛 [PluginException]，message 可直接展示。
  static PluginManifest parse(
    Object? raw, {
    String appVersion = kAppVersion,
    Set<String> hostCapabilities = kHostCapabilitiesAll,
    Set<String> allowedPermissions = kAllowedPermissionsMab,
    Set<String> installedSourceIds = const <String>{},
    bool allowReservedSourceIds = false,
  }) {
    if (raw is! Map) {
      throw const PluginException(
        'manifest-invalid',
        'plugin.json 不是合法的 JSON 对象',
      );
    }
    final format = raw['plugin'];
    if (format != 1) {
      throw PluginException(
        'manifest-invalid',
        '不支持的插件格式版本：${format ?? '缺失'}（当前仅支持 plugin: 1）',
      );
    }

    final id = _requireString(raw, 'id');
    if (!_kPluginIdPattern.hasMatch(id)) {
      throw const PluginException(
        'manifest-invalid',
        '插件 id 不合法：需为 1–32 位小写字母、数字或连字符，且以字母或数字开头',
      );
    }

    final name = _requireString(raw, 'name');
    if (name.runes.isEmpty || name.runes.length > 64) {
      throw const PluginException('manifest-invalid', '插件名称长度需为 1–64 个字符');
    }

    final version = _requireString(raw, 'version');
    if (!_kVersionPattern.hasMatch(version)) {
      throw PluginException('manifest-invalid', '插件版本号不合法：$version（需为 x.y.z）');
    }

    final capabilities = _parseStringList(
      raw['capabilities'],
      field: 'capabilities',
    );
    if (capabilities.toSet().length != capabilities.length) {
      throw const PluginException('manifest-invalid', 'capabilities 里有重复项');
    }
    if (capabilities.length > 8) {
      throw const PluginException('manifest-invalid', 'capabilities 最多声明 8 项');
    }
    for (final capability in capabilities) {
      if (!kKnownHostCapabilities.contains(capability)) {
        throw PluginException('manifest-invalid', '声明了未知能力：$capability');
      }
      if (capability == kHostCapabilityPlaybackEffectsV1 &&
          raw['kind'] == kLxScriptKind) {
        throw const PluginException(
          'manifest-invalid',
          '$kHostCapabilityPlaybackEffectsV1 仅支持普通插件声明',
        );
      }
      if (!hostCapabilities.contains(capability)) {
        throw PluginException(
          'unsupported-capability',
          '该插件需要更高版本的可颂音乐支持（需要可颂音乐 ≥ 1.2.0，能力 $capability 当前不可用）',
        );
      }
    }
    final hasEffectsCapability = capabilities.contains(
      kHostCapabilityPlaybackEffectsV1,
    );
    final rawSourcesForPure = raw['sources'];
    final hasSources =
        rawSourcesForPure is List && rawSourcesForPure.isNotEmpty;
    final pureEffectsData =
        hasEffectsCapability && capabilities.length == 1 && !hasSources;

    String? main;
    final rawMain = raw['main'];
    if (rawMain == null && pureEffectsData) {
      main = null;
    } else {
      final parsedMain = _requireString(raw, 'main');
      _validateRelativePath(parsedMain, field: 'main');
      if (!parsedMain.endsWith('.js')) {
        throw const PluginException('manifest-invalid', '入口脚本 main 必须以 .js 结尾');
      }
      main = parsedMain;
    }

    String? effectsDataPath;
    final rawEffects = raw['effects'];
    if (rawEffects != null) {
      if (!hasEffectsCapability) {
        throw const PluginException(
          'manifest-invalid',
          '声明 effects 前需在 capabilities 里加入 $kHostCapabilityPlaybackEffectsV1',
        );
      }
      if (rawEffects is! Map) {
        throw const PluginException('manifest-invalid', 'effects 必须是对象');
      }
      final dataPath = _requireString(rawEffects, 'data', scope: 'effects');
      _validateRelativePath(dataPath, field: 'effects.data');
      if (!dataPath.endsWith('.json')) {
        throw const PluginException(
          'manifest-invalid',
          'effects.data 必须是以 .json 结尾的相对路径',
        );
      }
      effectsDataPath = dataPath;
    }
    if (hasEffectsCapability && effectsDataPath == null) {
      throw const PluginException(
        'manifest-invalid',
        '声明 $kHostCapabilityPlaybackEffectsV1 时必须声明 effects.data',
      );
    }

    final hostRange = _optionalString(raw, 'host');
    if (hostRange != null && hostRange.trim().isNotEmpty) {
      final failure = _checkHostRange(hostRange, appVersion);
      if (failure != null) {
        throw PluginException('host-version', failure);
      }
    }

    final description = _optionalString(raw, 'description');
    if (description != null && description.runes.length > 500) {
      throw const PluginException('manifest-invalid', '插件简介不能超过 500 个字符');
    }
    for (final entry in <String, String?>{
      'homepage': _optionalString(raw, 'homepage'),
      'repository': _optionalString(raw, 'repository'),
      'bugs': _optionalString(raw, 'bugs'),
      'updateURL': _optionalString(raw, 'updateURL'),
    }.entries) {
      final value = entry.value;
      if (value != null && value.isNotEmpty && !value.startsWith('https://')) {
        throw PluginException(
          'manifest-invalid',
          '${entry.key} 仅支持 https:// 链接',
        );
      }
    }

    final permissions = _parseStringList(
      raw['permissions'],
      field: 'permissions',
    );
    for (final permission in permissions) {
      if (!kKnownPermissions.contains(permission)) {
        throw PluginException('manifest-invalid', '声明了未知权限：$permission');
      }
      if (!allowedPermissions.contains(permission)) {
        throw const PluginException(
          'unsupported-permission',
          '该插件需要更高版本的可颂音乐支持（需要可颂音乐 ≥ 1.2.0）',
        );
      }
    }
    if (permissions.toSet().length != permissions.length) {
      throw const PluginException('manifest-invalid', 'permissions 里有重复项');
    }

    final hosts = _parseStringList(raw['hosts'], field: 'hosts');
    if (hosts.length > 64) {
      throw const PluginException('manifest-invalid', 'hosts 最多声明 64 项');
    }
    for (final host in hosts) {
      if (!_kHostPattern.hasMatch(host.trim().toLowerCase())) {
        throw PluginException('manifest-invalid', 'hosts 里有不合法的域名：$host');
      }
    }
    if (permissions.contains('net') && hosts.isEmpty) {
      throw const PluginException(
        'manifest-invalid',
        '声明了 net 权限时必须同时声明 hosts 白名单',
      );
    }
    if (hosts.toSet().map((h) => h.toLowerCase()).toSet().length !=
        hosts.length) {
      throw const PluginException('manifest-invalid', 'hosts 里有重复项');
    }

    final secrets = _parseStringList(raw['secrets'], field: 'secrets');
    if (secrets.length > 16) {
      throw const PluginException('manifest-invalid', 'secrets 槽位最多 16 个');
    }
    for (final slot in secrets) {
      if (!_kSecretSlotPattern.hasMatch(slot)) {
        throw PluginException('manifest-invalid', 'secrets 槽位名不合法：$slot');
      }
    }
    if (secrets.toSet().length != secrets.length) {
      throw const PluginException('manifest-invalid', 'secrets 里有重复槽位');
    }
    if (permissions.contains('secrets') && secrets.isEmpty) {
      throw const PluginException(
        'manifest-invalid',
        '声明了 secrets 权限时必须同时声明 secrets 槽位',
      );
    }
    if (secrets.isNotEmpty && !permissions.contains('secrets')) {
      throw const PluginException(
        'manifest-invalid',
        '声明了 secrets 槽位时必须同时声明 secrets 权限',
      );
    }

    final locales = _optionalString(raw, 'locales');
    if (locales != null && locales.isNotEmpty) {
      _validateRelativePath(locales, field: 'locales');
    }
    final kindRaw = _optionalString(raw, 'kind');
    final kind = kindRaw == null || kindRaw.isEmpty ? kPluginKind : kindRaw;
    if (kind != kPluginKind && kind != kLxScriptKind) {
      throw PluginException('manifest-invalid', '不支持的插件类型：$kind');
    }
    if (pureEffectsData) {
      if (kind != kPluginKind) {
        throw const PluginException(
          'manifest-invalid',
          '纯音效数据插件只支持普通插件类型 plugin',
        );
      }
      if (permissions.isNotEmpty) {
        throw const PluginException(
          'manifest-invalid',
          '纯音效数据插件不能声明 permissions',
        );
      }
      if (hosts.isNotEmpty || secrets.isNotEmpty) {
        throw const PluginException(
          'manifest-invalid',
          '纯音效数据插件不能声明 hosts 或 secrets',
        );
      }
    }

    final rawSources = raw['sources'];
    if (pureEffectsData) {
      // 纯音效数据插件允许省略或传空 sources。
    } else if (rawSources is! List || rawSources.isEmpty) {
      throw const PluginException('manifest-invalid', 'sources 必须是非空数组');
    }
    if (!pureEffectsData && (rawSources as List).length > 8) {
      throw const PluginException('manifest-invalid', 'sources 最多声明 8 个来源');
    }
    final sources = <PluginSourceDecl>[];
    final seenSourceIds = <String>{};
    final sourceItems = rawSources is List ? rawSources : const <Object?>[];
    for (final item in sourceItems) {
      final decl = _parseSourceDecl(item);
      if (!seenSourceIds.add(decl.id)) {
        throw PluginException(
          'manifest-invalid',
          'sources 里有重复的来源 id：${decl.id}',
        );
      }
      if (kReservedSourceIds.contains(decl.id) && !allowReservedSourceIds) {
        throw PluginException(
          'reserved-source-id',
          '来源 id「${decl.id}」是保留 id，请换一个（例如 ${decl.id}-alt）',
        );
      }
      if (installedSourceIds.contains(decl.id)) {
        throw PluginException(
          'source-conflict',
          '来源 id「${decl.id}」已被其他已安装插件占用',
        );
      }
      for (final capability in decl.requires) {
        if (capability == kHostCapabilityPlaybackEffectsV1) {
          throw const PluginException(
            'manifest-invalid',
            '$kHostCapabilityPlaybackEffectsV1 只能声明在顶层 capabilities',
          );
        }
        if (!kKnownHostCapabilities.contains(capability)) {
          throw PluginException(
            'unsupported-capability',
            '声明了未知能力：$capability',
          );
        }
        if (!hostCapabilities.contains(capability)) {
          throw PluginException(
            'unsupported-capability',
            '该插件需要更高版本的可颂音乐支持（需要可颂音乐 ≥ 1.2.0，能力 $capability 当前不可用）',
          );
        }
      }
      sources.add(decl);
    }

    return PluginManifest(
      id: id,
      name: name,
      version: version,
      main: main,
      hostRange: hostRange,
      author: _optionalString(raw, 'author'),
      description: description,
      homepage: _optionalString(raw, 'homepage'),
      repository: _optionalString(raw, 'repository'),
      bugs: _optionalString(raw, 'bugs'),
      updateURL: _optionalString(raw, 'updateURL'),
      locales: locales,
      permissions: List<String>.unmodifiable(permissions),
      hosts: List<String>.unmodifiable(hosts),
      secrets: List<String>.unmodifiable(secrets),
      capabilities: List<String>.unmodifiable(capabilities),
      effectsDataPath: effectsDataPath,
      sources: List<PluginSourceDecl>.unmodifiable(sources),
      kind: kind,
    );
  }

  static PluginSourceDecl _parseSourceDecl(Object? raw) {
    if (raw is! Map) {
      throw const PluginException('manifest-invalid', 'sources 的每一项都必须是对象');
    }
    final id = _requireString(raw, 'id', scope: 'sources[]');
    if (!_kPluginIdPattern.hasMatch(id)) {
      throw PluginException('manifest-invalid', '来源 id 不合法：$id');
    }
    final name = _requireString(raw, 'name', scope: 'sources[]');
    if (name.runes.isEmpty || name.runes.length > 32) {
      throw const PluginException(
        'manifest-invalid',
        '来源名称（sources[].name）长度需为 1–32 个字符',
      );
    }
    final rawShort = _optionalString(raw, 'shortName');
    final shortName = (rawShort == null || rawShort.trim().isEmpty)
        ? String.fromCharCodes(name.runes.take(4))
        : rawShort.trim();
    if (shortName.runes.isEmpty || shortName.runes.length > 6) {
      throw const PluginException(
        'manifest-invalid',
        '来源短名（sources[].shortName）长度需为 1–6 个字符',
      );
    }
    int? colorRgb;
    final rawColor = _optionalString(raw, 'color');
    if (rawColor != null && rawColor.isNotEmpty) {
      if (!_kColorPattern.hasMatch(rawColor)) {
        throw PluginException(
          'manifest-invalid',
          '来源颜色格式不合法：$rawColor（需为 #RRGGBB）',
        );
      }
      colorRgb = int.parse(rawColor.substring(1), radix: 16);
    }
    final requires = _parseStringList(
      raw['requires'],
      field: 'sources[].requires',
    );
    if (requires.isEmpty) {
      throw const PluginException(
        'manifest-invalid',
        'sources[].requires 不能为空',
      );
    }
    final notice = _optionalString(raw, 'enableNotice');
    if (notice != null && notice.runes.length > 200) {
      throw const PluginException(
        'manifest-invalid',
        'enableNotice 不能超过 200 个字符',
      );
    }
    return PluginSourceDecl(
      id: id,
      name: name,
      shortName: shortName,
      requires: List<String>.unmodifiable(requires),
      colorRgb: colorRgb,
      enableNotice: notice == null || notice.isEmpty ? null : notice,
    );
  }

  static String _requireString(
    Map<dynamic, dynamic> raw,
    String key, {
    String scope = 'plugin.json',
  }) {
    final value = raw[key];
    if (value is! String || value.trim().isEmpty) {
      throw PluginException('manifest-invalid', '$scope 缺少必填字段：$key');
    }
    return value.trim();
  }

  static String? _optionalString(Map<dynamic, dynamic> raw, String key) {
    final value = raw[key];
    if (value == null) return null;
    if (value is! String) {
      throw PluginException('manifest-invalid', '字段 $key 必须是字符串');
    }
    return value.trim();
  }

  static List<String> _parseStringList(Object? raw, {required String field}) {
    if (raw == null) return const <String>[];
    if (raw is! List) {
      throw PluginException('manifest-invalid', '字段 $field 必须是字符串数组');
    }
    final result = <String>[];
    for (final item in raw) {
      if (item is! String || item.trim().isEmpty) {
        throw PluginException('manifest-invalid', '字段 $field 里的每一项都必须是非空字符串');
      }
      result.add(item.trim());
    }
    return result;
  }

  static void _validateRelativePath(String path, {required String field}) {
    if (path.startsWith('/') ||
        path.contains('\\') ||
        path.contains('..') ||
        path.contains('\u0000')) {
      throw PluginException('manifest-invalid', '字段 $field 必须是不含 .. 的相对路径');
    }
  }

  /// 校验 `host` 范围；通过返回 null，不通过返回给用户看的原因。
  static String? _checkHostRange(String range, String appVersion) {
    final tokens = range
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty);
    if (tokens.isEmpty) return null;
    for (final token in tokens) {
      final match = _kHostConditionPattern.firstMatch(token);
      if (match == null) {
        return '插件声明的可颂音乐版本范围不合法：$token';
      }
      final op = match.group(1) ?? '=';
      final target = match.group(2)!;
      if (target == '*') continue;
      final cmp = compareVersionNames(appVersion, target);
      final ok = switch (op) {
        '>=' => cmp >= 0,
        '>' => cmp > 0,
        '<=' => cmp <= 0,
        '<' => cmp < 0,
        _ => cmp == 0,
      };
      if (!ok) {
        final minPart = op == '>=' || op == '>' ? target : null;
        return minPart == null
            ? '该插件需要可颂音乐 $range（当前 $appVersion）'
            : '该插件需要可颂音乐 ≥ $minPart（当前 $appVersion）';
      }
    }
    return null;
  }
}

/// 语义版本比较：返回负数/0/正数。只接受 `x.y.z`。
int comparePluginVersions(String a, String b) {
  final left = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  final right = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  for (var i = 0; i < 3; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l.compareTo(r);
  }
  return 0;
}
