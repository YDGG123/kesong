import 'plugin_manifest.dart';
import 'plugin_signature.dart';

/// 安装来源（M-A 只有「文件」；M-B 增补 url / source）。
class PluginOrigin {
  const PluginOrigin.file() : type = 'file', url = null, sourceUrl = null;
  const PluginOrigin.bundled() : type = 'bundled', url = null, sourceUrl = null;
  const PluginOrigin.url(this.url) : type = 'url', sourceUrl = null;
  const PluginOrigin.source(this.url, this.sourceUrl) : type = 'source';

  final String type;
  final String? url;
  final String? sourceUrl;

  String get label => switch (type) {
    'bundled' => '内置',
    'url' => '网址安装',
    'source' => '插件源',
    _ => '文件',
  };

  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': type,
    if (url != null) 'url': url,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
  };

  static PluginOrigin fromJson(Object? raw) {
    if (raw is! Map) return const PluginOrigin.file();
    final type = raw['type'];
    final url = raw['url'] is String ? raw['url'] as String : null;
    final sourceUrl = raw['sourceUrl'] is String
        ? raw['sourceUrl'] as String
        : null;
    return switch (type) {
      'bundled' => const PluginOrigin.bundled(),
      'url' when url != null => PluginOrigin.url(url),
      'source' when url != null => PluginOrigin.source(url, sourceUrl),
      _ => const PluginOrigin.file(),
    };
  }
}

/// 确认安装时用户同意的授权快照（用于 M-B 判断更新是否扩大权限）。
class PluginApprovalSnapshot {
  const PluginApprovalSnapshot({
    required this.permissions,
    required this.hosts,
    required this.secrets,
    required this.requires,
    this.sourceIds = const <String>[],
    this.capabilities = const <String>[],
  });

  final List<String> permissions;
  final List<String> hosts;
  final List<String> secrets;

  /// 扁平化的能力清单：`sourceId:capability`（如 `hello-music:search@1`）。
  final List<String> requires;

  /// 确认时插件声明的来源 id 列表（用于判断更新是否新增来源）。
  final List<String> sourceIds;

  /// 顶层声明的宿主级能力（如 `playback.effects@1`）。
  final List<String> capabilities;

  factory PluginApprovalSnapshot.fromManifest(PluginManifest manifest) {
    final requires = <String>[
      for (final source in manifest.sources)
        for (final capability in source.requires) '${source.id}:$capability',
    ]..sort();
    final sourceIds = manifest.sources.map((s) => s.id).toList()..sort();
    final capabilities = manifest.capabilities.toList()..sort();
    return PluginApprovalSnapshot(
      permissions: List<String>.unmodifiable(
        manifest.permissions.toList()..sort(),
      ),
      hosts: List<String>.unmodifiable(manifest.hosts.toList()..sort()),
      secrets: List<String>.unmodifiable(manifest.secrets.toList()..sort()),
      requires: List<String>.unmodifiable(requires),
      sourceIds: List<String>.unmodifiable(sourceIds),
      capabilities: List<String>.unmodifiable(capabilities),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'permissions': permissions,
    'hosts': hosts,
    'secrets': secrets,
    'requires': requires,
    'sourceIds': sourceIds,
    'capabilities': capabilities,
  };

  static PluginApprovalSnapshot fromJson(Object? raw) {
    List<String> list(Object? value) {
      if (value is! List) return const <String>[];
      return List<String>.unmodifiable(value.whereType<String>());
    }

    if (raw is! Map) {
      return const PluginApprovalSnapshot(
        permissions: <String>[],
        hosts: <String>[],
        secrets: <String>[],
        requires: <String>[],
        sourceIds: <String>[],
        capabilities: <String>[],
      );
    }
    final requires = list(raw['requires']);
    var sourceIds = list(raw['sourceIds']);
    if (sourceIds.isEmpty && requires.isNotEmpty) {
      // 兼容 M-A 已安装记录：旧快照没有 sourceIds，从 requires 前缀还原。
      sourceIds = List<String>.unmodifiable(
        <String>{
          for (final capability in requires)
            if (capability.contains(':'))
              capability.substring(0, capability.indexOf(':')),
        }.toList()..sort(),
      );
    }
    return PluginApprovalSnapshot(
      permissions: list(raw['permissions']),
      hosts: list(raw['hosts']),
      secrets: list(raw['secrets']),
      requires: requires,
      sourceIds: sourceIds,
      capabilities: list(raw['capabilities']),
    );
  }
}

/// 音质档位从低到高；插件在 `playback.audio@1` 里声明 `qualities` 时使用这套值。
const List<String> kPlaybackQualityOrder = <String>[
  'standard',
  'high',
  'lossless',
];

/// 清洗并排序插件声明的音质档位（忽略未知值，去重，由低到高）。
List<String> normalizePlaybackQualities(Iterable<Object?> values) {
  final set = <String>{};
  for (final value in values) {
    if (value is! String) continue;
    final normalized = value.trim().toLowerCase();
    if (kPlaybackQualityOrder.contains(normalized)) set.add(normalized);
  }
  final result = set.toList()
    ..sort(
      (a, b) => kPlaybackQualityOrder
          .indexOf(a)
          .compareTo(kPlaybackQualityOrder.indexOf(b)),
    );
  return List<String>.unmodifiable(result);
}

/// 已下架的内置官方插件：升级启动时自动卸载旧的 bundled 安装。
const Set<String> kRetiredBundledPluginIds = <String>{
  'kesong-kuwo',
  'kesong-haitang',
  'kesong-vkeys',
};

int normalizeLxPriority(Object? raw) {
  final value = raw is num ? raw.round() : 0;
  if (value > 1) return 1;
  if (value < -1) return -1;
  return value;
}

/// 已安装插件记录（KV `kesong.plugins.v1` 的数组元素）。
class InstalledPluginRecord {
  const InstalledPluginRecord({
    required this.id,
    required this.version,
    required this.enabled,
    required this.digest,
    required this.approvedDigest,
    required this.approved,
    required this.origin,
    required this.installedAt,
    required this.approvedAt,
    this.starting = false,
    this.lastError,
    this.signer,
    this.qualities = const <String>[],
    this.lxAllowHttp = false,
    this.lxPriority = 0,
  });

  final String id;
  final String version;
  final bool enabled;

  /// 最近一次启动/启用时重算的安装目录内容摘要（= approvedDigest 才算可信）。
  final String digest;
  final String approvedDigest;
  final PluginApprovalSnapshot approved;
  final PluginOrigin origin;
  final int installedAt;
  final int approvedAt;

  /// 启动打点：activate 前写 true，成功后清除；下次启动遇到 true 不自动启动。
  final bool starting;
  final String? lastError;

  /// 首次安装/更新时固定的插件签名者（TOFU）；未签名插件为 null。
  final PluginSignerInfo? signer;

  /// 最近一次成功启用时从插件注册的音质声明里收集到的档位（由低到高）。
  final List<String> qualities;

  /// 仅洛雪兼容脚本生效：是否允许脚本的网络请求与播放地址使用 HTTP 明文。
  final bool lxAllowHttp;

  /// 仅洛雪兼容脚本生效：取流优先级（1 优先 / 0 普通 / -1 后置）。
  final int lxPriority;

  bool get digestMatches => digest.isNotEmpty && digest == approvedDigest;
  bool get isSigned => signer != null;
  bool get isOfficialSigned => signer?.isOfficial ?? false;

  InstalledPluginRecord copyWith({
    String? version,
    bool? enabled,
    String? digest,
    String? approvedDigest,
    PluginApprovalSnapshot? approved,
    PluginOrigin? origin,
    int? installedAt,
    int? approvedAt,
    bool? starting,
    Object? lastError = _unset,
    Object? signer = _unset,
    List<String>? qualities,
    bool? lxAllowHttp,
    int? lxPriority,
  }) {
    return InstalledPluginRecord(
      id: id,
      version: version ?? this.version,
      enabled: enabled ?? this.enabled,
      digest: digest ?? this.digest,
      approvedDigest: approvedDigest ?? this.approvedDigest,
      approved: approved ?? this.approved,
      origin: origin ?? this.origin,
      installedAt: installedAt ?? this.installedAt,
      approvedAt: approvedAt ?? this.approvedAt,
      starting: starting ?? this.starting,
      lastError: identical(lastError, _unset)
          ? this.lastError
          : lastError as String?,
      signer: identical(signer, _unset)
          ? this.signer
          : signer as PluginSignerInfo?,
      qualities: qualities == null
          ? this.qualities
          : List<String>.unmodifiable(qualities),
      lxAllowHttp: lxAllowHttp ?? this.lxAllowHttp,
      lxPriority: lxPriority ?? this.lxPriority,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'version': version,
    'enabled': enabled,
    'digest': digest,
    'approvedDigest': approvedDigest,
    'approved': approved.toJson(),
    'origin': origin.toJson(),
    'installedAt': installedAt,
    'approvedAt': approvedAt,
    'starting': starting,
    if (lastError != null) 'lastError': lastError,
    if (signer != null) 'signer': signer!.toJson(),
    if (qualities.isNotEmpty) 'qualities': qualities,
    if (lxAllowHttp) 'lxAllowHttp': true,
    if (lxPriority != 0) 'lxPriority': lxPriority,
  };

  static InstalledPluginRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final version = raw['version'];
    if (id is! String || id.isEmpty || version is! String || version.isEmpty) {
      return null;
    }
    final approvedDigest = raw['approvedDigest'] is String
        ? raw['approvedDigest'] as String
        : (raw['digest'] is String ? raw['digest'] as String : '');
    return InstalledPluginRecord(
      id: id,
      version: version,
      enabled: raw['enabled'] == true,
      digest: raw['digest'] is String
          ? raw['digest'] as String
          : approvedDigest,
      approvedDigest: approvedDigest,
      approved: PluginApprovalSnapshot.fromJson(raw['approved']),
      origin: PluginOrigin.fromJson(raw['origin']),
      installedAt: raw['installedAt'] is num
          ? (raw['installedAt'] as num).toInt()
          : 0,
      approvedAt: raw['approvedAt'] is num
          ? (raw['approvedAt'] as num).toInt()
          : 0,
      starting: raw['starting'] == true,
      lastError: raw['lastError'] is String ? raw['lastError'] as String : null,
      signer: PluginSignerInfo.fromJson(raw['signer']),
      qualities: normalizePlaybackQualities(
        raw['qualities'] is List ? raw['qualities'] as List : const <Object?>[],
      ),
      lxAllowHttp: raw['lxAllowHttp'] == true,
      lxPriority: normalizeLxPriority(raw['lxPriority']),
    );
  }

  static const Object _unset = Object();
}

/// 更新时旧授权快照 → 新清单的扩大判定（§10.4）。
class PluginApprovalChange {
  const PluginApprovalChange({
    required this.fromVersion,
    required this.toVersion,
    required this.addedPermissions,
    required this.addedHosts,
    required this.addedSecrets,
    required this.addedRequires,
    required this.addedSourceIds,
    this.addedCapabilities = const <String>[],
  });

  final String fromVersion;
  final String toVersion;
  final List<String> addedPermissions;
  final List<String> addedHosts;
  final List<String> addedSecrets;

  /// 新增能力（`sourceId:capability`）。
  final List<String> addedRequires;
  final List<String> addedSourceIds;
  final List<String> addedCapabilities;

  /// permissions / hosts / secrets / sources / 顶层 capabilities 任一扩大即需完整确认。
  bool get requiresFullConfirm =>
      addedPermissions.isNotEmpty ||
      addedHosts.isNotEmpty ||
      addedSecrets.isNotEmpty ||
      addedRequires.isNotEmpty ||
      addedSourceIds.isNotEmpty ||
      addedCapabilities.isNotEmpty;

  bool get hasAnyAddition => requiresFullConfirm;

  factory PluginApprovalChange.assess({
    required PluginApprovalSnapshot approved,
    required PluginManifest next,
    required String fromVersion,
  }) {
    final nextSnapshot = PluginApprovalSnapshot.fromManifest(next);
    List<String> added(List<String> oldValues, List<String> newValues) {
      final oldSet = oldValues.toSet();
      final result =
          newValues.where((value) => !oldSet.contains(value)).toList()..sort();
      return List<String>.unmodifiable(result);
    }

    return PluginApprovalChange(
      fromVersion: fromVersion,
      toVersion: next.version,
      addedPermissions: added(approved.permissions, nextSnapshot.permissions),
      addedHosts: added(approved.hosts, nextSnapshot.hosts),
      addedSecrets: added(approved.secrets, nextSnapshot.secrets),
      addedRequires: added(approved.requires, nextSnapshot.requires),
      addedSourceIds: added(approved.sourceIds, nextSnapshot.sourceIds),
      addedCapabilities: added(
        approved.capabilities,
        nextSnapshot.capabilities,
      ),
    );
  }
}
