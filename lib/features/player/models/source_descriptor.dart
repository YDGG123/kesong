import 'package:material_ui/material_ui.dart';

import 'track.dart';

/// 音源来源：内置三源，或某个插件提供的源。
sealed class SourceOrigin {
  const SourceOrigin();

  const factory SourceOrigin.builtin() = BuiltinSourceOrigin;
  const factory SourceOrigin.plugin(String pluginId) = PluginSourceOrigin;

  Map<String, dynamic> toJson();

  static SourceOrigin fromJson(Object? raw) {
    if (raw is Map && raw['type'] == 'plugin') {
      final id = raw['pluginId'];
      if (id is String && id.isNotEmpty) return SourceOrigin.plugin(id);
    }
    return const SourceOrigin.builtin();
  }
}

final class BuiltinSourceOrigin extends SourceOrigin {
  const BuiltinSourceOrigin();

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{'type': 'builtin'};

  @override
  bool operator ==(Object other) => other is BuiltinSourceOrigin;

  @override
  int get hashCode => 0xb0117;

  @override
  String toString() => 'builtin';
}

final class PluginSourceOrigin extends SourceOrigin {
  const PluginSourceOrigin(this.pluginId);

  final String pluginId;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': 'plugin',
    'pluginId': pluginId,
  };

  @override
  bool operator ==(Object other) =>
      other is PluginSourceOrigin && other.pluginId == pluginId;

  @override
  int get hashCode => pluginId.hashCode;

  @override
  String toString() => 'plugin:$pluginId';
}

/// 一个可搜索音源的描述：名称、徽标色、能力、来源与排序。
///
/// UI 只认它，不认 `MusicSource` 枚举；`MusicSource` 只是 `id` 的值对象。
@immutable
class SourceDescriptor {
  const SourceDescriptor({
    required this.id,
    required this.name,
    required this.shortName,
    required this.color,
    this.capabilities = const <String>{},
    this.origin = const SourceOrigin.builtin(),
    this.order = 100,
    this.icon,
  });

  final String id;
  final String name;
  final String shortName;
  final Color color;

  /// 如 `search@1`、`songs@1`、`playback.audio@1`、`lyrics@1`。
  final Set<String> capabilities;
  final SourceOrigin origin;

  /// 越小越靠前；内置三源 10/20/30，插件源默认 100，按 id 次序兜底。
  final int order;
  final IconData? icon;

  MusicSource get source => MusicSource(id, name);

  bool get isBuiltin => origin is BuiltinSourceOrigin;
  bool get isPlugin => origin is PluginSourceOrigin;

  String? get pluginId => origin is PluginSourceOrigin
      ? (origin as PluginSourceOrigin).pluginId
      : null;

  bool hasCapability(String capability) => capabilities.contains(capability);

  SourceDescriptor copyWith({
    String? name,
    String? shortName,
    Color? color,
    Set<String>? capabilities,
    SourceOrigin? origin,
    int? order,
    IconData? icon,
  }) {
    return SourceDescriptor(
      id: id,
      name: name ?? this.name,
      shortName: shortName ?? this.shortName,
      color: color ?? this.color,
      capabilities: capabilities ?? this.capabilities,
      origin: origin ?? this.origin,
      order: order ?? this.order,
      icon: icon ?? this.icon,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SourceDescriptor &&
      other.id == id &&
      other.name == name &&
      other.shortName == shortName &&
      other.color == color &&
      other.origin == origin &&
      other.order == order &&
      other.icon == icon &&
      _sameSet(other.capabilities, capabilities);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    shortName,
    color,
    origin,
    order,
    icon,
    Object.hashAllUnordered(capabilities),
  );

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  @override
  String toString() => 'SourceDescriptor($id, $name, $origin)';
}
