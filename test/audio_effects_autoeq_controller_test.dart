import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/audio_effects/audio_effect_autoeq.dart';
import 'package:kesong/features/audio_effects/audio_effect_autoeq_response.dart';
import 'package:kesong/features/audio_effects/audio_effect_models.dart';
import 'package:kesong/features/audio_effects/audio_effect_plugin_data.dart';
import 'package:kesong/features/audio_effects/audio_effects_bridge.dart';
import 'package:kesong/features/audio_effects/audio_effects_controller.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';

class _FakeBridge implements AudioEffectsBridge {
  final List<AudioEffectConfig> configs = <AudioEffectConfig>[];

  @override
  Future<AudioEffectsNativeResult> setConfig(AudioEffectConfig config) async {
    configs.add(config);
    return const AudioEffectsNativeResult(applied: true, attached: true);
  }

  @override
  Future<AudioEffectsNativeResult> getState() async =>
      const AudioEffectsNativeResult(applied: true, attached: true);
}

class _FakePluginManager extends PluginManagerNotifier {
  _FakePluginManager(this.initial);

  final PluginManagerState initial;

  @override
  PluginManagerState build() => initial;

  void emit(PluginManagerState next) {
    state = next;
  }
}

AudioEffectHeadphoneCorrection _builtIn(
  String id,
  String name, {
  double preampDb = -4.0,
}) {
  return AudioEffectHeadphoneCorrection(
    id: id,
    name: name,
    brand: name.split(' ').first,
    type: AudioEffectHeadphoneType.overEar,
    source: AudioEffectCorrectionSource.builtIn,
    preampDb: preampDb,
    filters: const <AudioEffectAutoEqFilter>[
      AudioEffectAutoEqFilter(
        type: AudioEffectFilterType.lowShelf,
        fcHz: 105,
        gainDb: 3.2,
        q: 0.71,
      ),
      AudioEffectAutoEqFilter(
        type: AudioEffectFilterType.peak,
        fcHz: 1800,
        gainDb: -2.0,
        q: 1.4,
      ),
      AudioEffectAutoEqFilter(
        type: AudioEffectFilterType.highShelf,
        fcHz: 10000,
        gainDb: -1.5,
        q: 0.71,
      ),
    ],
  );
}

AudioEffectPluginData _pluginData({bool withPresetCorrection = true}) {
  return AudioEffectPluginData(
    pluginId: 'autoeq-ext',
    pluginName: 'AutoEq 扩展包',
    pluginVersion: '1.2.0',
    packs: const <AudioEffectPluginPresetPack>[
      AudioEffectPluginPresetPack(
        id: 'plugin:autoeq-ext:pack:0',
        name: '工作室包',
        presets: <AudioEffectPluginPreset>[
          AudioEffectPluginPreset(
            id: 'plugin:autoeq-ext:preset:0:0',
            name: '深夜人声',
            curve: AudioEffectCurve(
              bands: <double>[1, 1, 2, 2, 0, -1, -1, 0, 0, 0],
              bassDb: 1.0,
              trebleDb: -1.0,
            ),
          ),
        ],
      ),
    ],
    corrections: withPresetCorrection
        ? const <AudioEffectHeadphoneCorrection>[
            AudioEffectHeadphoneCorrection(
              id: 'plugin:autoeq-ext:hifiman-edition-xs',
              name: 'HiFiMAN Edition XS',
              brand: 'HiFiMAN',
              type: AudioEffectHeadphoneType.overEar,
              source: AudioEffectCorrectionSource.plugin,
              preampDb: -6.7,
              pluginId: 'autoeq-ext',
              pluginName: 'AutoEq 扩展包',
              pluginVersion: '1.2.0',
              filters: <AudioEffectAutoEqFilter>[
                AudioEffectAutoEqFilter(
                  type: AudioEffectFilterType.peak,
                  fcHz: 1800,
                  gainDb: -2.0,
                  q: 1.4,
                ),
              ],
            ),
          ]
        : const <AudioEffectHeadphoneCorrection>[],
  );
}

class _Harness {
  _Harness({
    MemoryKeyValueStore? store,
    AppSettings settings = const AppSettings(),
    List<AudioEffectHeadphoneCorrection>? builtIns,
    PluginManagerState pluginState = const PluginManagerState(
      bootstrapped: true,
    ),
  }) : store = store ?? MemoryKeyValueStore(),
       bridge = _FakeBridge() {
    final loaderBuiltIns =
        builtIns ??
        <AudioEffectHeadphoneCorrection>[
          _builtIn('builtin:a', 'Sony WH-1000XM5'),
          _builtIn('builtin:b', 'Sennheiser HD 600', preampDb: -3.5),
        ];
    pluginManager = _FakePluginManager(pluginState);
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        audioEffectsBridgeProvider.overrideWithValue(bridge),
        initialAppSettingsProvider.overrideWithValue(settings),
        audioEffectBuiltInAutoEqLoaderProvider.overrideWithValue(
          () async => loaderBuiltIns,
        ),
        pluginManagerProvider.overrideWith(() => pluginManager),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final _FakeBridge bridge;
  late final _FakePluginManager pluginManager;
  late final ProviderContainer container;

  AudioEffectsController get controller =>
      container.read(audioEffectsControllerProvider.notifier);
  AudioEffectsState get state => container.read(audioEffectsControllerProvider);

  Future<void> ready() => controller.ready;

  void dispose() => container.dispose();
}

const String _sampleParametricEq = '''
Preamp: -6.2 dB
Filter 1: ON LSC Fc 105 Hz Gain 4.0 dB Q 0.71
Filter 2: ON PK Fc 1800 Hz Gain -2.5 dB Q 1.41
Filter 3: ON HSC Fc 10000 Hz Gain -1.5 dB Q 0.71
''';

const String _sampleShareJson = '''
{
  "format": "kesong.audioEffects.headphoneCorrection",
  "version": 1,
  "name": "我的测试耳机",
  "brand": "TestAudio",
  "type": "in-ear",
  "preampDb": -5.0,
  "filters": [
    {"type": "PK", "fcHz": 3000, "gainDb": 3.0, "q": 1.2}
  ]
}
''';

void main() {
  group('AutoEq 控制器', () {
    test('内置校正加载、选择 / 开关 / 取消选择与原生配置联动', () async {
      final h = _Harness();
      await h.ready();
      expect(h.state.builtInAutoEq.length, 2);
      expect(
        h.state.builtInAutoEq.first.source,
        AudioEffectCorrectionSource.builtIn,
      );
      expect(h.state.selectedAutoEqId, isNull);
      expect(h.state.autoEqEnabled, isFalse);

      // 未选择时原生 autoEq 按关闭下发。
      expect(
        (h.bridge.configs.last.toNativeMap()['autoEq'] as Map)['enabled'],
        isFalse,
      );

      expect(h.controller.selectAutoEq('missing'), isFalse);
      expect(h.controller.selectAutoEq('builtin:a'), isTrue);
      expect(h.state.selectedAutoEqId, 'builtin:a');
      expect(h.state.lastBuiltInAutoEqId, 'builtin:a');
      expect(h.state.autoEqEnabled, isTrue);
      final mapped = h.bridge.configs.last.toNativeMap()['autoEq'] as Map;
      expect(mapped['enabled'], isTrue);
      expect(mapped['preampDb'], -4.0);
      expect((mapped['filters'] as List).length, 3);
      expect((mapped['filters'] as List).first, containsPair('type', 'LSC'));

      h.controller.setAutoEqEnabled(false);
      expect(h.state.autoEqEnabled, isFalse);
      expect(h.state.selectedAutoEqId, 'builtin:a');
      expect(
        (h.bridge.configs.last.toNativeMap()['autoEq'] as Map)['enabled'],
        isFalse,
      );

      h.controller.setAutoEqEnabled(true);
      expect(h.state.autoEqEnabled, isTrue);
      h.controller.selectAutoEq(null);
      expect(h.state.selectedAutoEqId, isNull);
      expect(h.state.autoEqEnabled, isFalse);
      // 清空后 lastBuiltIn 仍保留，下次插件停用时能回退。
      expect(h.state.lastBuiltInAutoEqId, 'builtin:a');
      h.dispose();
    });

    test('导入 ParametricEQ / JSON、校验、重名覆盖与持久化恢复', () async {
      final store = MemoryKeyValueStore();
      final h = _Harness(store: store);
      await h.ready();

      expect(
        h.controller.importAutoEq(rawText: _sampleParametricEq),
        '请输入耳机校正名称',
      );
      expect(
        h.controller.importAutoEq(
          rawText: 'Preamp: -2 dB\nGraphicEQ: 20 0; 100 1; 1000 0',
          rawName: 'Graphic',
        ),
        contains('GraphicEQ'),
      );
      expect(
        h.controller.importAutoEq(
          rawText: _sampleParametricEq,
          rawName: 'Sony WH-1000XM5',
        ),
        '已有同名的内置耳机校正，请换一个名称',
      );

      expect(
        h.controller.importAutoEq(
          rawText: _sampleParametricEq,
          rawName: '我的首条导入',
        ),
        isNull,
      );
      expect(h.state.importedAutoEq.length, 1);
      final imported = h.state.importedAutoEq.single;
      expect(imported.source, AudioEffectCorrectionSource.imported);
      expect(imported.name, '我的首条导入');
      expect(imported.filters.length, 3);
      expect(imported.preampDb, -6.2);
      expect(imported.importedAt, isNotNull);
      expect(imported.rawName, '我的首条导入');
      expect(h.state.selectedAutoEqId, imported.id);
      expect(h.state.autoEqEnabled, isTrue);
      expect(
        (h.bridge.configs.last.toNativeMap()['autoEq'] as Map)['preampDb'],
        -6.2,
      );

      // 同名未确认覆盖时拦截，确认覆盖后保留原 id。
      expect(
        h.controller.importAutoEq(
          rawText: _sampleParametricEq,
          rawName: '我的首条导入',
        ),
        contains('可改名保留两份或覆盖'),
      );
      expect(
        h.controller.importAutoEq(
          rawText: _sampleParametricEq,
          rawName: '我的首条导入',
          overwrite: true,
        ),
        isNull,
      );
      expect(h.state.importedAutoEq.length, 1);
      expect(h.state.importedAutoEq.single.id, imported.id);

      // JSON 分享格式自动带出名称与品牌，不填 rawName 也能导入。
      expect(h.controller.importAutoEq(rawText: _sampleShareJson), isNull);
      expect(h.state.importedAutoEq.length, 2);
      final fromJson = h.state.importedAutoEq.last;
      expect(fromJson.name, '我的测试耳机');
      expect(fromJson.brand, 'TestAudio');
      expect(fromJson.type, AudioEffectHeadphoneType.inEar);
      expect(fromJson.preampDb, -5.0);
      expect(h.state.selectedAutoEqId, fromJson.id);

      // 修改内置选择后持久化并重建控制器，自动恢复导入列表与选中的内置。
      expect(h.controller.selectAutoEq('builtin:b'), isTrue);
      await h.controller.flush();
      h.dispose();

      final restored = _Harness(store: store);
      await restored.ready();
      expect(restored.state.importedAutoEq.length, 2);
      expect(restored.state.importedAutoEq.first.name, '我的首条导入');
      expect(restored.state.importedAutoEq.last.name, '我的测试耳机');
      expect(restored.state.selectedAutoEqId, 'builtin:b');
      expect(restored.state.autoEqEnabled, isTrue);
      expect(restored.state.lastBuiltInAutoEqId, 'builtin:b');
      restored.dispose();
    });

    test('删除导入时选中项回退最近内置或取消选择，并提示一次', () async {
      final h = _Harness();
      await h.ready();
      expect(h.controller.selectAutoEq('builtin:b'), isTrue);
      expect(
        h.controller.importAutoEq(
          rawText: _sampleParametricEq,
          rawName: '待删除耳机',
        ),
        isNull,
      );
      final importedId = h.state.importedAutoEq.single.id;
      expect(h.state.selectedAutoEqId, importedId);
      final seqBefore = h.state.autoEqNoticeSeq;

      expect(h.controller.deleteImportedAutoEq(importedId), isTrue);
      expect(h.state.importedAutoEq, isEmpty);
      expect(h.state.selectedAutoEqId, 'builtin:b');
      expect(h.state.autoEqEnabled, isTrue);
      expect(h.state.autoEqNoticeSeq, seqBefore + 1);
      expect(h.state.autoEqNotice, contains('Sennheiser HD 600'));
      h.controller.clearAutoEqNotice();
      expect(h.state.autoEqNotice, isNull);

      // 没有最近内置选择时删除选中导入回到「未选择」。
      final h2 = _Harness();
      await h2.ready();
      expect(
        h2.controller.importAutoEq(
          rawText: _sampleParametricEq,
          rawName: '孤立导入',
        ),
        isNull,
      );
      final isolatedId = h2.state.importedAutoEq.single.id;
      expect(h2.controller.deleteImportedAutoEq(isolatedId), isTrue);
      expect(h2.state.selectedAutoEqId, isNull);
      expect(h2.state.autoEqEnabled, isFalse);
      expect(h2.state.autoEqNotice, contains('已取消选择'));
      // 不存在的 id 删除返回 false。
      expect(h2.controller.deleteImportedAutoEq('missing'), isFalse);
      h.dispose();
      h2.dispose();
    });

    test('插件耳机校正与只读预设可应用，停用后分别回退内置与自定义预设', () async {
      final pluginState = PluginManagerState(
        bootstrapped: true,
        effectsData: <String, AudioEffectPluginData>{
          'autoeq-ext': _pluginData(),
        },
      );
      final h = _Harness(pluginState: pluginState);
      await h.ready();
      expect(h.state.pluginData.keys, contains('autoeq-ext'));
      expect(h.state.pluginAutoEq.length, 1);
      expect(h.state.pluginPresets.length, 1);
      expect(h.state.hasPluginPresets, isTrue);

      // 先选一个自定义预设与一个内置耳机校正作为回退目标。
      expect(h.controller.saveCustomPreset('我的回退预设'), isNull);
      final customId = h.state.activePresetId;
      expect(customId, isNot(kAudioEffectsFlatPresetId));
      expect(h.controller.selectAutoEq('builtin:a'), isTrue);

      // 应用插件预设：不改 activePresetId（回退目标仍保留），只读且 dirty=false。
      expect(
        h.controller.selectPluginPreset('plugin:autoeq-ext:preset:0:0'),
        isTrue,
      );
      expect(h.state.activePluginPresetId, 'plugin:autoeq-ext:preset:0:0');
      expect(h.state.activePluginPreset?.name, '深夜人声');
      expect(h.state.activePresetId, customId);
      expect(h.state.dirty, isFalse);
      expect(h.state.curve.bassDb, 1.0);

      // 选择插件耳机校正。
      const pluginCorrectionId = 'plugin:autoeq-ext:hifiman-edition-xs';
      expect(h.controller.selectAutoEq(pluginCorrectionId), isTrue);
      expect(
        h.state.selectedAutoEq?.source,
        AudioEffectCorrectionSource.plugin,
      );
      expect(h.state.lastBuiltInAutoEqId, 'builtin:a');
      expect(
        (h.bridge.configs.last.toNativeMap()['autoEq'] as Map)['enabled'],
        isTrue,
      );

      // 插件被停用 / 数据被清空。
      h.pluginManager.emit(const PluginManagerState(bootstrapped: true));
      await h.controller.flush();
      expect(h.state.pluginData, isEmpty);
      expect(h.state.pluginAutoEq, isEmpty);
      expect(h.state.activePluginPresetId, isNull);
      expect(h.state.activePresetId, customId);
      expect(h.state.activePreset?.name, '我的回退预设');
      expect(h.state.curve.sameAs(h.state.activePreset!.curve), isTrue);
      expect(h.state.dirty, isFalse);
      expect(h.state.selectedAutoEqId, 'builtin:a');
      expect(h.state.autoEqEnabled, isTrue);
      expect(h.state.autoEqNotice, contains('插件预设已停用'));
      expect(h.state.autoEqNotice, contains('耳机校正'));
      expect(h.state.autoEqNotice, contains('Sony WH-1000XM5'));
      h.dispose();
    });

    test('重启时插件尚未启动先保留插件选择，启动后缺失再回退并提示', () async {
      final store = MemoryKeyValueStore();
      final pluginState = PluginManagerState(
        bootstrapped: true,
        effectsData: <String, AudioEffectPluginData>{
          'autoeq-ext': _pluginData(),
        },
      );
      final h = _Harness(store: store, pluginState: pluginState);
      await h.ready();
      expect(h.controller.selectAutoEq('builtin:a'), isTrue);
      expect(
        h.controller.selectAutoEq('plugin:autoeq-ext:hifiman-edition-xs'),
        isTrue,
      );
      expect(
        h.controller.selectPluginPreset('plugin:autoeq-ext:preset:0:0'),
        isTrue,
      );
      await h.controller.flush();
      h.dispose();

      // 重启：插件管理器尚未 bootstrap，effectsData 为空。
      final booting = _Harness(
        store: store,
        pluginState: const PluginManagerState(bootstrapped: false),
      );
      await booting.ready();
      expect(
        booting.state.selectedAutoEqId,
        'plugin:autoeq-ext:hifiman-edition-xs',
      );
      expect(
        booting.state.activePluginPresetId,
        'plugin:autoeq-ext:preset:0:0',
      );
      expect(booting.state.autoEqNotice, isNull);

      // 插件启动完成但没有提供之前的数据 → 回退。
      booting.pluginManager.emit(const PluginManagerState(bootstrapped: true));
      await booting.controller.flush();
      expect(booting.state.selectedAutoEqId, 'builtin:a');
      expect(booting.state.autoEqEnabled, isTrue);
      expect(booting.state.activePluginPresetId, isNull);
      expect(booting.state.activePresetId, kAudioEffectsFlatPresetId);
      expect(booting.state.autoEqNotice, contains('回退到'));
      booting.dispose();
    });
  });

  group('AutoEq 频响与配置序列化', () {
    test('频响计算覆盖 PK / LSC / HSC 且叠加预衰减，非法频率安全回退', () {
      final correction = _builtIn('builtin:a', 'Test', preampDb: -4.0);
      final values = <double>[
        for (final f in <double>[20, 100, 1000, 1800, 5000, 10000, 20000])
          audioEffectAutoEqResponseDb(correction, f),
      ];
      expect(values.every((v) => v.isFinite), isTrue);
      expect(audioEffectAutoEqResponseDb(correction, 0), -4.0);
      expect(audioEffectAutoEqResponseDb(correction, -10), -4.0);
      final samples = sampleAudioEffectAutoEqResponse(correction, count: 16);
      expect(samples.length, 16);
      expect(samples.every((v) => v.isFinite), isTrue);
      // 1.8kHz 附近的峰衰减会让该点低于预衰减（负增益）。
      expect(values[3], lessThan(-4.0));
    });

    test('AudioEffectConfig.toNativeMap 默认 autoEq 关闭且结构稳定', () {
      const config = AudioEffectConfig(
        revision: 7,
        enabled: true,
        curve: AudioEffectCurve(),
      );
      final map = config.toNativeMap();
      expect(map['autoEq'], <String, Object?>{
        'enabled': false,
        'preampDb': 0.0,
        'filters': const <Object?>[],
      });
      final withCorrection = AudioEffectConfig(
        revision: 8,
        enabled: true,
        curve: const AudioEffectCurve(),
        autoEqEnabled: true,
        autoEq: _builtIn('builtin:a', 'Test'),
      ).toNativeMap();
      final autoEq = withCorrection['autoEq'] as Map;
      expect(autoEq['enabled'], true);
      expect((autoEq['filters'] as List).length, 3);
      expect(jsonDecode(jsonEncode(withCorrection))['autoEq']['enabled'], true);
    });
  });
}
