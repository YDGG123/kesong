import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../models/source_descriptor.dart';
import '../models/track.dart';

/// 保留来源 id 的默认排序权重：官方插件注册同名来源时沿用原有顺序。
const Map<String, int> kReservedSourceOrder = <String, int>{
  'kugou': 10,
  'qq': 20,
  'kuwo': 30,
};

/// 已注册的插件源描述符（由 PluginManager 在插件启动/停止时整体写入）。
class PluginSourceDescriptorsNotifier extends Notifier<List<SourceDescriptor>> {
  @override
  List<SourceDescriptor> build() => const <SourceDescriptor>[];

  void setAll(List<SourceDescriptor> next) {
    state = List<SourceDescriptor>.unmodifiable(next);
  }

  void clear() => state = const <SourceDescriptor>[];
}

final pluginSourceDescriptorsProvider =
    NotifierProvider<PluginSourceDescriptorsNotifier, List<SourceDescriptor>>(
      PluginSourceDescriptorsNotifier.new,
    );

/// 当前可用的源：全部由已运行插件提供，按 `order` 再按 `id` 稳定排序。
final sourceRegistryProvider = Provider<List<SourceDescriptor>>((ref) {
  final plugins = ref.watch(pluginSourceDescriptorsProvider);
  final seen = <String>{};
  final deduped = <SourceDescriptor>[];
  for (final source in plugins) {
    if (seen.add(source.id)) deduped.add(source);
  }
  deduped.sort((a, b) {
    final byOrder = a.order.compareTo(b.order);
    if (byOrder != 0) return byOrder;
    return a.id.compareTo(b.id);
  });
  return List<SourceDescriptor>.unmodifiable(deduped);
});

/// 当前参与搜索/播放的源（按启用顺序）。
final enabledSourcesProvider = Provider<List<SourceDescriptor>>((ref) {
  return ref.watch(sourceRegistryProvider);
});

/// 按 id 查描述符；未知 id 返回 null（UI 显示「来源未启用」）。
final sourceDescriptorProvider = Provider.family<SourceDescriptor?, String>((
  ref,
  id,
) {
  for (final d in ref.watch(sourceRegistryProvider)) {
    if (d.id == id) return d;
  }
  return null;
});

/// 描述符的显示名；未知源回退为 id 本身。
String sourceDisplayName(List<SourceDescriptor> registry, String id) {
  if (id == MusicSource.local.id) return MusicSource.local.label;
  for (final d in registry) {
    if (d.id == id) return d.name;
  }
  return id.isEmpty ? '来源未启用' : id;
}

/// 描述符的短名（胶囊用），未知源回退为显示名。
String sourceShortName(List<SourceDescriptor> registry, String id) {
  if (id == MusicSource.local.id) return '本地';
  for (final d in registry) {
    if (d.id == id) return d.shortName;
  }
  return sourceDisplayName(registry, id);
}

/// 描述符的徽标色；未知源用主题兜底色。
Color sourceColor(List<SourceDescriptor> registry, String id) {
  for (final d in registry) {
    if (d.id == id) return d.color;
  }
  return KesongSourceColors.of(id);
}

/// 把描述符列表转成按顺序排列的 `MusicSource` id 列表（供调试/测试）。
List<MusicSource> sourceOrder(List<SourceDescriptor> descriptors) =>
    descriptors.map((d) => d.source).toList(growable: false);
