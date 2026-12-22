import 'dart:ui' show Color;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/player/models/source_descriptor.dart';
import 'package:kesong/features/player/models/track.dart';

SourceDescriptor _pluginSource(
  String id, {
  int order = 100,
  String? name,
  String pluginId = 'sample.plugin',
  Set<String> capabilities = const <String>{'search@1', 'playback.audio@1'},
}) {
  return SourceDescriptor(
    id: id,
    name: name ?? '插件源 $id',
    shortName: name ?? id,
    color: KesongSourceColors.of(id),
    capabilities: capabilities,
    origin: SourceOrigin.plugin(pluginId),
    order: order,
  );
}

void main() {
  group('SourceRegistry 默认状态（全部来源由插件提供）', () {
    test('没有任何插件源时来源列表为空', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(sourceRegistryProvider), isEmpty);
      expect(container.read(enabledSourcesProvider), isEmpty);
      expect(container.read(sourceDescriptorProvider('kugou')), isNull);
    });

    test('来源品牌色已收进 tokens，且三源互不相同', () {
      expect(KesongSourceColors.of('kugou'), KesongSourceColors.kugou);
      expect(KesongSourceColors.of('qq'), KesongSourceColors.qq);
      expect(KesongSourceColors.of('kuwo'), KesongSourceColors.kuwo);
      expect(<Color>{
        KesongSourceColors.kugou,
        KesongSourceColors.qq,
        KesongSourceColors.kuwo,
      }, hasLength(3));
    });

    test('显示名工具：未知源回退为 id，绝不回退成酷狗', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(pluginSourceDescriptorsProvider.notifier).setAll(
        <SourceDescriptor>[
          _pluginSource('kugou', name: '酷狗'),
          _pluginSource('qq', name: 'QQ 音乐'),
        ],
      );
      final registry = container.read(sourceRegistryProvider);

      expect(sourceDisplayName(registry, 'kugou'), '酷狗');
      expect(sourceShortName(registry, 'qq'), 'QQ 音乐');
      expect(sourceDisplayName(registry, 'ghost-source'), 'ghost-source');
      expect(sourceShortName(registry, 'ghost-source'), 'ghost-source');
      expect(sourceDisplayName(registry, ''), '来源未启用');
      expect(sourceColor(registry, 'kugou'), KesongSourceColors.kugou);
      expect(
        sourceColor(registry, 'ghost-source'),
        KesongSourceColors.of('ghost-source'),
      );
      expect(
        sourceColor(registry, 'ghost-source') == KesongSourceColors.kugou,
        isFalse,
      );
    });

    test('Track 里的未知来源不会被当成酷狗显示', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final registry = container.read(sourceRegistryProvider);
      final track = Track(
        id: 'ghost-source:1',
        source: MusicSource.fromId('ghost-source'),
        title: '歌',
        artist: '人',
        ref: '1',
      );
      expect(sourceDisplayName(registry, track.source.id), 'ghost-source');
      expect(track.source == MusicSource.kugou, isFalse);
      expect(container.read(sourceDescriptorProvider('ghost-source')), isNull);
    });
  });

  group('插件源注册', () {
    test('插件源按 order 升序，同 order 按 id 稳定排序', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(pluginSourceDescriptorsProvider.notifier).setAll(
        <SourceDescriptor>[
          _pluginSource('zeta', order: 100),
          _pluginSource('alpha', order: 100),
          _pluginSource('early', order: 40),
          _pluginSource('late', order: 200),
        ],
      );

      final ids = container.read(sourceRegistryProvider).map((d) => d.id);
      expect(ids, <String>['early', 'alpha', 'zeta', 'late']);
      expect(
        container.read(enabledSourcesProvider).map((d) => d.id).toList(),
        <String>['early', 'alpha', 'zeta', 'late'],
      );
    });

    test('插件源描述符带来源与能力，可被按 id 查询', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(pluginSourceDescriptorsProvider.notifier).setAll(
        <SourceDescriptor>[
          _pluginSource(
            'itunes',
            name: 'iTunes 试听',
            pluginId: 'kesong.sample.itunes',
            capabilities: const <String>{'search@1', 'playback.audio@1'},
          ),
        ],
      );

      final descriptor = container.read(sourceDescriptorProvider('itunes'))!;
      expect(descriptor.name, 'iTunes 试听');
      expect(descriptor.shortName, 'iTunes 试听');
      expect(descriptor.isPlugin, isTrue);
      expect(descriptor.isBuiltin, isFalse);
      expect(descriptor.pluginId, 'kesong.sample.itunes');
      expect(descriptor.hasCapability('search@1'), isTrue);
      expect(descriptor.hasCapability('auth@1'), isFalse);
      expect(
        descriptor.origin,
        const SourceOrigin.plugin('kesong.sample.itunes'),
      );
      expect(
        sourceDisplayName(container.read(sourceRegistryProvider), 'itunes'),
        'iTunes 试听',
      );
    });

    test('清除插件源后恢复为空列表', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(pluginSourceDescriptorsProvider.notifier);
      notifier.setAll(<SourceDescriptor>[_pluginSource('temp')]);
      expect(container.read(sourceRegistryProvider), hasLength(1));
      notifier.clear();
      expect(container.read(sourceRegistryProvider), isEmpty);
      expect(container.read(sourceDescriptorProvider('temp')), isNull);
    });
  });

  group('SourceDescriptor / SourceOrigin 模型', () {
    test('SourceOrigin JSON 往返：builtin 与 plugin', () {
      const builtin = SourceOrigin.builtin();
      const plugin = SourceOrigin.plugin('p1');
      expect(SourceOrigin.fromJson(builtin.toJson()), builtin);
      expect(SourceOrigin.fromJson(plugin.toJson()), plugin);
      expect(SourceOrigin.fromJson(null), builtin);
      expect(
        SourceOrigin.fromJson(<String, dynamic>{'type': 'plugin'}),
        builtin,
      );
      expect(
        SourceOrigin.fromJson(<String, dynamic>{
          'type': 'plugin',
          'pluginId': 'p2',
        }),
        const SourceOrigin.plugin('p2'),
      );
      expect(
        const SourceOrigin.plugin('p1') == const SourceOrigin.plugin('p2'),
        isFalse,
      );
    });

    test('描述符相等性包含能力集合，与集合顺序无关', () {
      const a = SourceDescriptor(
        id: 's',
        name: '源',
        shortName: '源',
        color: KesongSourceColors.fallback,
        capabilities: <String>{'search@1', 'lyrics@1'},
      );
      const b = SourceDescriptor(
        id: 's',
        name: '源',
        shortName: '源',
        color: KesongSourceColors.fallback,
        capabilities: <String>{'lyrics@1', 'search@1'},
      );
      const c = SourceDescriptor(
        id: 's',
        name: '源',
        shortName: '源',
        color: KesongSourceColors.fallback,
        capabilities: <String>{'search@1'},
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == c, isFalse);
      expect(a.source, const MusicSource('s'));
    });

    test('插件源未指定颜色时按 id 稳定取色且不是酷狗蓝', () {
      final first = KesongSourceColors.of('plugin-x');
      final second = KesongSourceColors.of('plugin-x');
      expect(first, second);
      expect(KesongSourceColors.palette.contains(first), isTrue);
      expect(first == KesongSourceColors.kugou, isFalse);
      expect(KesongSourceColors.of(''), KesongSourceColors.fallback);
    });
  });
}
