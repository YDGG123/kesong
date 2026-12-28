import 'package:flutter/foundation.dart';

import '../models/track.dart';

/// 单个平台的适配信息：来源映射、公开标识、洛雪字段、展示信息。
///
/// 跨平台线路与洛雪平台映射都以这张表为唯一来源，不在业务代码里写死
/// 「QQ → 酷狗」之类的对应关系；插件源等新平台可以通过 [register] 动态补充。
@immutable
class PlatformAdapter {
  const PlatformAdapter({
    required this.sourceId,
    required this.lxPlatform,
    required this.displayName,
    required this.shortName,
    required this.lxDisplayName,
    this.lxIdFields = const <String>[],
    this.lxTypesHash = false,
    this.publicIdKeys = const <String>['ref'],
  });

  /// 可颂宿主/插件来源 id，例如 `kugou`、`qq`、`kuwo`、`netease`。
  final String sourceId;

  /// 洛雪平台号，例如 `kg`、`tx`、`kw`、`wy`。
  final String lxPlatform;

  /// 展示名（如「网易云音乐」）与短名（如「网易云」）。
  final String displayName;
  final String shortName;

  /// 洛雪脚本平台展示名（如「QQ音乐」，与脚本 inited 声明里的默认名称一致）。
  final String lxDisplayName;

  /// 洛雪 `musicInfo` 中需要写入曲目公开标识（`id`）的字段名列表。
  /// 例如 QQ 填 `songmid/mid/strMediaMid`，酷狗填 `hash`，酷我填 `rid/musicrid`。
  final List<String> lxIdFields;

  /// 洛雪 `_types` 里是否把酷狗 128K 的 `hash` 填成曲目标识。
  final bool lxTypesHash;

  /// 可以从 [Track.data] 里识别的公开标识键（不包含任何私有/凭证字段）。
  final List<String> publicIdKeys;

  String get lineLabel => '$shortName线路';

  /// 从曲目提取目标平台公开标识（只读公开字段，不携带私有 data）。
  Map<String, String> publicIdentifiers(Track track) {
    final out = <String, String>{};
    final ref = track.ref.trim();
    if (ref.isNotEmpty) out['ref'] = ref;
    for (final key in publicIdKeys) {
      if (out.containsKey(key)) continue;
      final raw = track.data[key];
      if (raw is String && raw.trim().isNotEmpty) {
        out[key] = raw.trim();
      } else if (raw is num && raw.isFinite) {
        out[key] = raw.toInt().toString();
      }
    }
    return out;
  }

  /// 给未知来源（插件动态 source id 等）兜底，保证平台无关流程仍可走通。
  factory PlatformAdapter.generic(MusicSource source) {
    final id = source.id.trim().isEmpty ? 'unknown' : source.id.trim();
    final label = source.label.trim().isEmpty ? id : source.label.trim();
    return PlatformAdapter(
      sourceId: id,
      lxPlatform: '',
      displayName: label,
      shortName: label.length > 4 ? label.substring(0, 4) : label,
      lxDisplayName: label,
      lxIdFields: const <String>[],
      publicIdKeys: const <String>['ref'],
    );
  }
}

/// 宿主内置四源 + 洛雪的默认适配表；也支持运行时注册插件平台适配。
class PlatformAdapterRegistry {
  PlatformAdapterRegistry({
    Iterable<PlatformAdapter> adapters = const <PlatformAdapter>[],
  }) {
    for (final adapter in adapters) {
      register(adapter);
    }
  }

  final Map<String, PlatformAdapter> _bySource = <String, PlatformAdapter>{};
  final Map<String, PlatformAdapter> _byLx = <String, PlatformAdapter>{};
  final List<String> _order = <String>[];

  void register(PlatformAdapter adapter) {
    if (adapter.sourceId.trim().isEmpty) return;
    if (!_bySource.containsKey(adapter.sourceId)) {
      _order.add(adapter.sourceId);
    }
    _bySource[adapter.sourceId] = adapter;
    if (adapter.lxPlatform.trim().isNotEmpty) {
      _byLx[adapter.lxPlatform.trim().toLowerCase()] = adapter;
    }
  }

  PlatformAdapter? bySourceId(String? sourceId) {
    final id = sourceId?.trim() ?? '';
    if (id.isEmpty) return null;
    return _bySource[id];
  }

  PlatformAdapter? byLxPlatform(String? platform) {
    final id = platform?.trim().toLowerCase() ?? '';
    if (id.isEmpty) return null;
    return _byLx[id];
  }

  /// 有适配表就取适配表，没有就按来源 id 生成兜底适配（插件动态平台）。
  PlatformAdapter adapterFor(MusicSource source) =>
      bySourceId(source.id) ?? PlatformAdapter.generic(source);

  /// 把插件/洛雪返回的来源标识（可颂 id 或洛雪平台号）归一成 [MusicSource]；空串返回 null。
  MusicSource? resolveSource(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return null;
    final adapter = bySourceId(value) ?? byLxPlatform(value);
    if (adapter != null) return MusicSource.fromId(adapter.sourceId);
    return MusicSource.fromId(value);
  }

  /// 洛雪平台号 → 宿主来源 id（未适配返回 null）。
  String? lxSourceId(String platform) => byLxPlatform(platform)?.sourceId;

  List<PlatformAdapter> get all =>
      List<PlatformAdapter>.unmodifiable(_order.map((id) => _bySource[id]!));

  List<PlatformAdapter> get lxAdapters => List<PlatformAdapter>.unmodifiable(
    _order
        .map((id) => _bySource[id]!)
        .where((adapter) => adapter.lxPlatform.isNotEmpty),
  );
}

/// 内置平台适配表：顺序保持原 QQ / 酷狗 / 酷我，再接网易云。
const List<PlatformAdapter> kBuiltinPlatformAdapters = <PlatformAdapter>[
  PlatformAdapter(
    sourceId: 'qq',
    lxPlatform: 'tx',
    displayName: 'QQ 音乐',
    shortName: 'QQ',
    lxDisplayName: 'QQ音乐',
    lxIdFields: <String>['songmid', 'mid', 'strMediaMid'],
    publicIdKeys: <String>['ref', 'songmid', 'mid', 'strMediaMid'],
  ),
  PlatformAdapter(
    sourceId: 'kugou',
    lxPlatform: 'kg',
    displayName: '酷狗',
    shortName: '酷狗',
    lxDisplayName: '酷狗音乐',
    lxIdFields: <String>['hash'],
    lxTypesHash: true,
    publicIdKeys: <String>['ref', 'hash', 'fileHash', 'FileHash'],
  ),
  PlatformAdapter(
    sourceId: 'kuwo',
    lxPlatform: 'kw',
    displayName: '酷我',
    shortName: '酷我',
    lxDisplayName: '酷我音乐',
    lxIdFields: <String>['rid', 'musicrid'],
    publicIdKeys: <String>['ref', 'rid', 'musicrid'],
  ),
  PlatformAdapter(
    sourceId: 'netease',
    lxPlatform: 'wy',
    displayName: '网易云音乐',
    shortName: '网易云',
    lxDisplayName: '网易云音乐',
    lxIdFields: <String>['songmid', 'mid', 'songId'],
    publicIdKeys: <String>['ref', 'songId', 'songmid', 'id'],
  ),
];

/// 全局平台适配表；插件/脚本如需新增特殊平台（如汽水）可在这里注册适配。
final PlatformAdapterRegistry platformAdapters = PlatformAdapterRegistry(
  adapters: kBuiltinPlatformAdapters,
);

/// 公开歌曲 DTO：只含公开字段，**绝不包含 `data`**，用于跨插件/跨平台传参。
Map<String, Object?> publicSongDto(Track track, {bool includeSource = true}) {
  return <String, Object?>{
    'id': track.ref,
    'title': track.title,
    'artists': <Map<String, Object?>>[
      <String, Object?>{'name': track.artist},
    ],
    if (track.album != null && track.album!.isNotEmpty)
      'album': <String, Object?>{'name': track.album},
    if (track.duration != null) 'durationMs': (track.duration! * 1000).round(),
    if (track.cover != null && track.cover!.isNotEmpty) 'coverUrl': track.cover,
    'vip': track.vip,
    if (track.quality != null && track.quality!.isNotEmpty)
      'quality': track.quality,
    if (includeSource) 'source': track.source.id,
  };
}

/// 候选曲目 DTO：带目标平台来源标识与公开字段，不含私有 `data`。
Map<String, Object?> publicCandidateDto(Track candidate) =>
    publicSongDto(candidate, includeSource: true);
