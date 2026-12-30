import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/audio_effects/audio_effect_models.dart';
import 'package:kesong/features/audio_effects/audio_effect_preset_codec.dart';
import 'package:kesong/features/audio_effects/audio_effect_presets.dart';
import 'package:kesong/features/audio_effects/audio_effects_bridge.dart';
import 'package:kesong/features/audio_effects/audio_effects_controller.dart';

class _FakeBridge implements AudioEffectsBridge {
  final List<AudioEffectConfig> configs = <AudioEffectConfig>[];
  AudioEffectsNativeResult result = const AudioEffectsNativeResult(
    applied: true,
    attached: true,
  );
  Completer<void>? gate;
  bool fail = false;

  @override
  Future<AudioEffectsNativeResult> setConfig(AudioEffectConfig config) async {
    configs.add(config);
    final pending = gate;
    if (pending != null) await pending.future;
    if (fail) return AudioEffectsNativeResult.unavailable;
    return result;
  }

  @override
  Future<AudioEffectsNativeResult> getState() async => result;
}

class _Harness {
  _Harness({AppSettings settings = const AppSettings()})
    : store = MemoryKeyValueStore(),
      bridge = _FakeBridge(),
      initialSettings = settings {
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        audioEffectsBridgeProvider.overrideWithValue(bridge),
        initialAppSettingsProvider.overrideWithValue(settings),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final _FakeBridge bridge;
  final AppSettings initialSettings;
  late final ProviderContainer container;

  AudioEffectsController get controller =>
      container.read(audioEffectsControllerProvider.notifier);

  AudioEffectsState get state => container.read(audioEffectsControllerProvider);

  AppSettings get settings => container.read(appSettingsProvider);

  Future<void> ready() async {
    await controller.ready;
  }

  Future<void> settle() async {
    await controller.flush();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  void dispose() => container.dispose();
}

void main() {
  group('音效模型与预设', () {
    test('内置 12 个预设 id/名称唯一，flat 为全零曲线', () {
      expect(kBuiltInAudioEffectPresets.length, 12);
      final ids = kBuiltInAudioEffectPresets.map((p) => p.id).toSet();
      final names = kBuiltInAudioEffectPresets.map((p) => p.name).toSet();
      expect(ids.length, 12);
      expect(names.length, 12);
      expect(kBuiltInAudioEffectPresets.map((p) => p.id).toList(), <String>[
        'flat',
        'pop',
        'rock',
        'vocal',
        'bass',
        'electronic',
        'jazz',
        'night',
        'clearVocal',
        'cinema',
        'acg',
        'warm',
      ]);
      expect(
        kBuiltInAudioEffectPresets.skip(8).map((p) => p.name).toList(),
        <String>['清澈人声', '电影感', 'ACG', '暖声'],
      );
      expect(kBuiltInAudioEffectPresets.every((p) => p.builtIn), isTrue);
      final flat = kBuiltInAudioEffectPresets.first;
      expect(flat.builtIn, isTrue);
      expect(flat.curve.preampDb, 0);
      expect(flat.curve.bands, everyElement(0));
      expect(flat.curve.bassDb, 0);
      expect(flat.curve.trebleDb, 0);
      expect(flat.curve.stereoWidth, 1.0);
      expect(flat.curve.limiter, isTrue);
      expect(flat.curve.autoPreamp, isTrue);
    });

    test('所有内置预设曲线都在合法范围内且可归一化', () {
      for (final preset in kBuiltInAudioEffectPresets) {
        final curve = preset.curve.normalized();
        expect(curve.bands.length, kAudioEffectBandCount);
        expect(curve.preampDb, inInclusiveRange(-12, 6));
        expect(curve.bands, everyElement(inInclusiveRange(-12, 12)));
        expect(curve.bassDb, inInclusiveRange(-12, 12));
        expect(curve.trebleDb, inInclusiveRange(-12, 12));
        expect(curve.stereoWidth, inInclusiveRange(0, 1.5));
        expect(curve.sameAs(preset.curve), isTrue);
      }
    });

    test('自动前级取最大正增益的相反数，手动前级叠加后夹取', () {
      const curve = AudioEffectCurve(
        preampDb: 2.0,
        autoPreamp: true,
        bands: <double>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
        bassDb: 4,
        trebleDb: 12,
      );
      expect(curve.autoPreampDb, -12);
      expect(curve.effectivePreampDb, -10);
      final noAuto = curve.copyWith(autoPreamp: false);
      expect(noAuto.effectivePreampDb, 2);
      const negative = AudioEffectCurve(
        bands: <double>[-1, -2, 0, 0, 0, 0, 0, 0, 0, 0],
        bassDb: -5,
        trebleDb: -2,
      );
      expect(negative.autoPreampDb, 0);
      expect(negative.effectivePreampDb, 0);
    });

    test('曲线规范化夹取越界值并保留一位小数增益 / 两位小数宽度', () {
      final raw = const AudioEffectCurve(
        preampDb: 99,
        bands: <double>[99, -99, 3.14159, 0, 0, 0, 0, 0, 0, 0],
        bassDb: -99,
        trebleDb: 99,
        stereoWidth: 9,
      ).normalized();
      expect(raw.preampDb, 6);
      expect(raw.bands[0], 12);
      expect(raw.bands[1], -12);
      expect(raw.bands[2], 3.1);
      expect(raw.bassDb, -12);
      expect(raw.trebleDb, 12);
      expect(raw.stereoWidth, 1.5);
      final nonFinite = const AudioEffectCurve(preampDb: double.nan)
          .normalized();
      expect(nonFinite.preampDb, 0);
      final negativeWidth = const AudioEffectCurve(stereoWidth: -3)
          .normalized();
      expect(negativeWidth.stereoWidth, 0);
    });

    test('曲线 JSON 往返与非法结构回退', () {
      final curve = kBuiltInAudioEffectPresets[5].curve;
      final decoded = AudioEffectCurve.tryParse(curve.toJson());
      expect(decoded, isNotNull);
      expect(decoded!.sameAs(curve), isTrue);
      expect(AudioEffectCurve.tryParse(<String, Object?>{}), isNull);
      expect(
        AudioEffectCurve.tryParse(<String, Object?>{
          'preampDb': 0,
          'bands': <double>[0, 0],
          'bassDb': 0,
          'trebleDb': 0,
          'stereoWidth': 1,
        }),
        isNull,
      );
      expect(
        AudioEffectCurve.tryParse(<String, Object?>{
          'preampDb': 'x',
          'bands': List<double>.filled(10, 0),
          'bassDb': 0,
          'trebleDb': 0,
          'stereoWidth': 1,
        }),
        isNull,
      );
      // JSON 里缺省布尔字段时走安全默认值。
      final partial = AudioEffectCurve.tryParse(<String, Object?>{
        'preampDb': 1,
        'bands': List<double>.filled(10, 0),
        'bassDb': 0,
        'trebleDb': 0,
        'stereoWidth': 0.8,
      });
      expect(partial, isNotNull);
      expect(partial!.autoPreamp, isTrue);
      expect(partial.limiter, isTrue);
    });

    test('自定义预设解析拒绝空 id/名称、超长名称和坏曲线', () {
      final base = <String, Object?>{
        'id': 'custom_1',
        'name': '测试',
        ...const AudioEffectCurve().toJson(),
      };
      expect(AudioEffectPreset.tryParseCustom(base)?.name, '测试');
      expect(AudioEffectPreset.tryParseCustom({...base, 'id': ''}), isNull);
      expect(AudioEffectPreset.tryParseCustom({...base, 'name': '  '}), isNull);
      expect(
        AudioEffectPreset.tryParseCustom({...base, 'name': '一二三四五六七八九十十一十二十三'}),
        isNull,
      );
      expect(
        AudioEffectPreset.tryParseCustom({
          ...base,
          'bands': <double>[0],
        }),
        isNull,
      );
    });
  });

  group('AppSettings 音效字段', () {
    test('旧版 JSON 缺字段回退默认值', () {
      final s = AppSettings.fromJson(<String, Object?>{
        'themeMode': 'dark',
        'downloadWifiOnly': true,
      });
      expect(s.audioEffectsEnabled, isFalse);
      expect(s.audioEffectPresetId, 'flat');
      expect(s.audioEffectWidth, 1.0);
      expect(s.audioEffectLimiter, isTrue);
    });

    test('音效字段 JSON 往返与非法值回退', () {
      const s = AppSettings(
        audioEffectsEnabled: true,
        audioEffectPresetId: 'pop',
        audioEffectWidth: 1.25,
        audioEffectLimiter: false,
      );
      final round = AppSettings.fromJson(s.toJson());
      expect(round, s);
      final bad = AppSettings.fromJson(<String, Object?>{
        'audioEffectsEnabled': 'yes',
        'audioEffectPresetId': '  ',
        'audioEffectWidth': 'wide',
        'audioEffectLimiter': 1,
      });
      expect(bad.audioEffectsEnabled, isFalse);
      expect(bad.audioEffectPresetId, 'flat');
      expect(bad.audioEffectWidth, 1.0);
      expect(bad.audioEffectLimiter, isTrue);
      final clamped = AppSettings.fromJson(<String, Object?>{
        'audioEffectWidth': 99,
      });
      expect(clamped.audioEffectWidth, 1.5);
    });

    test('syncAudioEffectSettings 合并更新并写盘一次', () async {
      final h = _Harness();
      final notifier = h.container.read(appSettingsProvider.notifier);
      notifier.syncAudioEffectSettings(
        enabled: true,
        presetId: 'rock',
        width: 1.2,
        limiter: false,
      );
      await Future<void>.delayed(Duration.zero);
      expect(h.settings.audioEffectsEnabled, isTrue);
      expect(h.settings.audioEffectPresetId, 'rock');
      expect(h.settings.audioEffectWidth, 1.2);
      expect(h.settings.audioEffectLimiter, isFalse);
      expect(
        h.store.values[kAppSettingsKey],
        contains('"audioEffectPresetId":"rock"'),
      );
      h.dispose();
    });
  });

  group('AudioEffectsController 启动与同步', () {
    test('首次启动读取默认 flat，并把设置推给原生', () async {
      final h = _Harness();
      await h.ready();
      expect(h.state.loaded, isTrue);
      expect(h.state.enabled, isFalse);
      expect(h.state.activePresetId, 'flat');
      expect(h.state.curve.sameAs(const AudioEffectCurve()), isTrue);
      expect(h.state.dirty, isFalse);
      expect(h.state.nativeApplied, isTrue);
      expect(h.state.nativeAttached, isTrue);
      expect(h.bridge.configs, isNotEmpty);
      final last = h.bridge.configs.last;
      expect(last.enabled, isFalse);
      expect(last.revision, greaterThan(0));
      expect(last.curve.bands, everyElement(0));
      expect(h.state.revision, last.revision);
      h.dispose();
    });

    test('原生桥不可用时保持可用，仅标记 applied/attached 为 false', () async {
      final h = _Harness();
      h.bridge.result = AudioEffectsNativeResult.unavailable;
      await h.ready();
      expect(h.state.loaded, isTrue);
      expect(h.state.nativeApplied, isFalse);
      expect(h.state.nativeAttached, isFalse);
      h.controller.setEnabled(true);
      await h.settle();
      expect(h.state.enabled, isTrue);
      expect(h.state.nativeApplied, isFalse);
      h.dispose();
    });

    test('选择内置预设更新曲线、设置与原生 revision 递增', () async {
      final h = _Harness();
      await h.ready();
      final firstRevision = h.state.revision;
      expect(h.controller.selectPreset('pop'), isTrue);
      await h.settle();
      final pop = kBuiltInAudioEffectPresets[1];
      expect(h.state.activePresetId, 'pop');
      expect(h.state.curve.sameAs(pop.curve), isTrue);
      expect(h.state.dirty, isFalse);
      expect(h.settings.audioEffectPresetId, 'pop');
      expect(h.settings.audioEffectWidth, 1.05);
      expect(h.settings.audioEffectLimiter, isTrue);
      expect(h.state.revision, greaterThan(firstRevision));
      expect(h.bridge.configs.last.revision, h.state.revision);
      expect(h.controller.selectPreset('nope'), isFalse);
      expect(h.state.activePresetId, 'pop');
      h.dispose();
    });

    test('调整增益/前级/声场/限幅/自动前级会夹取、标脏并推送', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('flat');
      await h.settle();
      h.controller.setBandDb(5, 99);
      h.controller.setPreampDb(-99);
      h.controller.setBassDb(5.55);
      h.controller.setTrebleDb(-3.04);
      h.controller.setStereoWidth(1.333);
      h.controller.setLimiter(false);
      h.controller.setAutoPreamp(false);
      h.controller.setBandDb(-1, 0);
      h.controller.setBandDb(10, 3);
      await h.settle();
      final curve = h.state.curve;
      expect(curve.bands[5], 12);
      expect(curve.preampDb, -12);
      expect(curve.bassDb, 5.6);
      expect(curve.trebleDb, -3);
      expect(curve.stereoWidth, 1.33);
      expect(curve.limiter, isFalse);
      expect(curve.autoPreamp, isFalse);
      expect(h.state.dirty, isTrue);
      expect(h.settings.audioEffectWidth, 1.33);
      expect(h.settings.audioEffectLimiter, isFalse);
      final last = h.bridge.configs.last;
      expect(last.curve.bands[5], 12);
      expect(last.curve.stereoWidth, 1.33);
      expect(last.curve.limiter, isFalse);
      expect(last.curve.autoPreamp, isFalse);
      h.dispose();
    });

    test('主开关更新设置和原生，不改变当前曲线与 dirty', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('vocal');
      h.controller.setBandDb(1, 2.0);
      await h.settle();
      final before = h.state.curve;
      expect(h.state.dirty, isTrue);
      h.controller.setEnabled(true);
      await h.settle();
      expect(h.state.enabled, isTrue);
      expect(h.settings.audioEffectsEnabled, isTrue);
      expect(h.bridge.configs.last.enabled, isTrue);
      expect(h.state.curve.sameAs(before), isTrue);
      expect(h.state.dirty, isTrue);
      h.controller.setEnabled(true); // 重复调用不重复推送
      final calls = h.bridge.configs.length;
      h.controller.setEnabled(true);
      await h.settle();
      expect(h.bridge.configs.length, calls);
      h.dispose();
    });

    test('恢复当前预设把 dirty 清掉', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('rock');
      await h.settle();
      h.controller.setBandDb(3, -6);
      expect(h.state.dirty, isTrue);
      expect(h.controller.revertToPreset(), isTrue);
      await h.settle();
      expect(h.state.dirty, isFalse);
      expect(
        h.state.curve.sameAs(
          kBuiltInAudioEffectPresets.firstWhere((p) => p.id == 'rock').curve,
        ),
        isTrue,
      );
      h.dispose();
    });

    test('快速连续拖动时草稿合并保存，原生 revision 单调递增且最终一致', () async {
      final h = _Harness();
      await h.ready();
      final startCount = h.bridge.configs.length;
      for (var i = 0; i < 80; i += 1) {
        h.controller.setBandDb(5, (i % 25) - 12);
      }
      await h.settle();
      // 最后一次 i=79：79%25=4，4-12=-8。
      expect(h.state.curve.bands[5], -8);
      final calls = h.bridge.configs.sublist(startCount);
      expect(calls.length, 80);
      for (var i = 1; i < calls.length; i += 1) {
        expect(calls[i].revision, greaterThan(calls[i - 1].revision));
      }
      expect(calls.last.revision, h.state.revision);
      expect(calls.last.curve.bands[5], -8);
      final draft = jsonDecode(h.store.values[kAudioEffectsDraftKey]!) as Map;
      final savedCurve = draft['curve'] as Map;
      expect((savedCurve['bands'] as List)[5], -8);
      h.dispose();
    });
  });

  group('自定义预设与草稿持久化', () {
    test('保存、覆盖同名自定义预设、重启后恢复', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('pop');
      h.controller.setBandDb(0, 6);
      expect(h.controller.saveCustomPreset(' 我的流行 '), isNull);
      await h.settle();
      expect(h.state.customPresets.length, 1);
      expect(h.state.customPresets.first.name, '我的流行');
      expect(h.state.activePresetId, h.state.customPresets.first.id);
      expect(h.state.dirty, isFalse);
      expect(h.settings.audioEffectPresetId, h.state.activePresetId);
      expect(h.store.values[kAudioEffectsCustomPresetsKey], contains('我的流行'));

      final customId = h.state.customPresets.first.id;
      h.controller.setBandDb(1, -4);
      expect(h.state.dirty, isTrue);
      expect(h.controller.saveCustomPreset('我的流行'), isNull);
      await h.settle();
      expect(h.state.customPresets.length, 1);
      expect(h.state.customPresets.first.id, customId);
      expect(h.state.customPresets.first.curve.bands[1], -4);
      expect(h.state.dirty, isFalse);

      // 用同一份存储与持久化后的设置模拟重启。
      final savedSettings = h.settings;
      final store = h.store;
      final bridge = _FakeBridge();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          audioEffectsBridgeProvider.overrideWithValue(bridge),
          initialAppSettingsProvider.overrideWithValue(savedSettings),
        ],
      );
      final controller2 = container.read(
        audioEffectsControllerProvider.notifier,
      );
      await controller2.ready;
      final state2 = container.read(audioEffectsControllerProvider);
      expect(state2.loaded, isTrue);
      expect(state2.customPresets.length, 1);
      expect(state2.activePresetId, customId);
      expect(state2.curve.bands[0], 6);
      expect(state2.curve.bands[1], -4);
      expect(state2.dirty, isFalse);
      expect(bridge.configs.last.revision, greaterThan(0));
      container.dispose();
      h.dispose();
    });

    test('未保存的草稿重启后保留，dirty 只表示偏离命名预设', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('jazz');
      h.controller.setBandDb(7, 5.5);
      h.controller.setStereoWidth(1.4);
      h.controller.setEnabled(true);
      await h.settle();
      expect(h.state.dirty, isTrue);

      final store = h.store;
      final savedSettings = h.settings;
      final bridge = _FakeBridge();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          audioEffectsBridgeProvider.overrideWithValue(bridge),
          initialAppSettingsProvider.overrideWithValue(savedSettings),
        ],
      );
      final controller2 = container.read(
        audioEffectsControllerProvider.notifier,
      );
      await controller2.ready;
      final state2 = container.read(audioEffectsControllerProvider);
      expect(state2.activePresetId, 'jazz');
      expect(state2.curve.bands[7], 5.5);
      expect(state2.curve.stereoWidth, 1.4);
      expect(state2.dirty, isTrue);
      expect(state2.enabled, isTrue);
      expect(bridge.configs.last.enabled, isTrue);
      expect(bridge.configs.last.curve.bands[7], 5.5);
      container.dispose();
      h.dispose();
    });

    test('保存校验：空名、超长、内置重名、数量上限', () async {
      final h = _Harness();
      await h.ready();
      expect(h.controller.saveCustomPreset('   '), '请输入预设名称');
      expect(h.controller.saveCustomPreset('十二个字的预设名称啊啊啊啊'), '预设名称最多 12 个字符');
      expect(h.controller.saveCustomPreset('原声'), '名称与内置预设重复');
      expect(h.controller.saveCustomPreset('Flat'), isNull);
      await h.settle();
      expect(h.state.customPresets.length, 1);
      // 已存在 1 个，再加到 20 个，第 21 个被拒绝。
      for (var i = 2; i <= 20; i += 1) {
        expect(h.controller.saveCustomPreset('预设$i'), isNull);
      }
      await h.settle();
      expect(h.state.customPresets.length, 20);
      expect(h.controller.saveCustomPreset('预设21'), '最多保存 20 个自定义预设');
      expect(h.state.customPresets.length, 20);
      h.dispose();
    });

    test('12 个字符边界可用，13 个被拒绝', () async {
      final h = _Harness();
      await h.ready();
      expect(h.controller.saveCustomPreset('一二三四五六七八九十甲乙'), isNull);
      await h.settle();
      expect(h.state.customPresets.single.name.runes.length, 12);
      expect(h.controller.saveCustomPreset('一二三四五六七八九十甲乙丙'), isNotNull);
      h.dispose();
    });

    test('删除自定义预设：删当前回退 flat，删非当前保留曲线与预设', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('rock');
      h.controller.saveCustomPreset('摇滚二');
      await h.settle();
      final firstId = h.state.customPresets.first.id;
      expect(h.controller.deleteCustomPreset('flat'), isFalse);

      h.controller.selectPreset('night');
      await h.settle();
      h.controller.setBandDb(0, 1);
      expect(h.controller.deleteCustomPreset(firstId), isTrue);
      await h.settle();
      expect(h.state.activePresetId, 'night');
      expect(h.state.customPresets, isEmpty);
      expect(h.settings.audioEffectPresetId, 'night');

      h.controller.saveCustomPreset('夜间二');
      await h.settle();
      final secondId = h.state.customPresets.first.id;
      h.controller.selectPreset(secondId);
      await h.settle();
      expect(h.state.activePresetId, secondId);
      expect(h.controller.deleteCustomPreset(secondId), isTrue);
      await h.settle();
      expect(h.state.activePresetId, 'flat');
      expect(h.state.curve.sameAs(const AudioEffectCurve()), isTrue);
      expect(h.state.dirty, isFalse);
      expect(h.settings.audioEffectPresetId, 'flat');

      // 重启后删除结果保持。
      final store = h.store;
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          audioEffectsBridgeProvider.overrideWithValue(_FakeBridge()),
          initialAppSettingsProvider.overrideWithValue(h.settings),
        ],
      );
      final controller2 = container.read(
        audioEffectsControllerProvider.notifier,
      );
      await controller2.ready;
      final state2 = container.read(audioEffectsControllerProvider);
      expect(state2.customPresets, isEmpty);
      expect(state2.activePresetId, 'flat');
      expect(state2.dirty, isFalse);
      container.dispose();
      h.dispose();
    });

    test('损坏的自定义预设/草稿 JSON 被忽略，未知预设回退 flat', () async {
      final store = MemoryKeyValueStore();
      store.values[kAudioEffectsCustomPresetsKey] = '{bad json';
      store.values[kAudioEffectsDraftKey] = jsonEncode(<String, Object?>{
        'presetId': 'ghost',
        'curve': <String, Object?>{
          'bands': <double>[1],
        },
      });
      final bridge = _FakeBridge();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          audioEffectsBridgeProvider.overrideWithValue(bridge),
          initialAppSettingsProvider.overrideWithValue(
            const AppSettings(audioEffectPresetId: 'missing'),
          ),
        ],
      );
      final controller = container.read(
        audioEffectsControllerProvider.notifier,
      );
      await controller.ready;
      final state = container.read(audioEffectsControllerProvider);
      expect(state.loaded, isTrue);
      expect(state.customPresets, isEmpty);
      expect(state.activePresetId, 'flat');
      expect(state.curve.sameAs(const AudioEffectCurve()), isTrue);
      expect(state.dirty, isFalse);
      container.dispose();
    });

    test('非法条目混在自定义预设列表中只跳过坏条目', () async {
      final store = MemoryKeyValueStore();
      final valid = AudioEffectPreset(
        id: 'custom_ok',
        name: '有效',
        curve: kBuiltInAudioEffectPresets[1].curve,
      );
      store.values[kAudioEffectsCustomPresetsKey] = jsonEncode(
        <String, Object?>{
          'version': 1,
          'presets': <Object?>[
            <String, Object?>{'id': '', 'name': '坏'},
            valid.toJson(),
            valid.toJson(), // 重复 id 跳过
            <String, Object?>{
              ...valid.toJson(),
              'id': 'custom_dup',
              'name': '有效',
            },
          ],
        },
      );
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          audioEffectsBridgeProvider.overrideWithValue(_FakeBridge()),
          initialAppSettingsProvider.overrideWithValue(
            const AppSettings(audioEffectPresetId: 'custom_ok'),
          ),
        ],
      );
      final controller = container.read(
        audioEffectsControllerProvider.notifier,
      );
      await controller.ready;
      final state = container.read(audioEffectsControllerProvider);
      expect(state.customPresets.length, 1);
      expect(state.activePresetId, 'custom_ok');
      expect(state.curve.sameAs(kBuiltInAudioEffectPresets[1].curve), isTrue);
      container.dispose();
    });

    test('深拷贝：修改某个 band 不影响原预设曲线和其他 band', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('pop');
      await h.settle();
      final before = h.state.curve.bands.toList();
      h.controller.setBandDb(0, 7);
      expect(h.state.curve.bands[0], 7);
      for (var i = 1; i < kAudioEffectBandCount; i += 1) {
        expect(h.state.curve.bands[i], before[i]);
      }
      final pop = kBuiltInAudioEffectPresets[1];
      expect(pop.curve.bands[0], before[0]);
      h.dispose();
    });
  });

  group('均衡器重置与自定义预设重命名', () {
    test('重置均衡器只清零 10 段，保留搁架/宽度/前级/限幅并保持 dirty', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('pop');
      h.controller.setBassDb(4.5);
      h.controller.setTrebleDb(-2);
      h.controller.setStereoWidth(1.25);
      h.controller.setPreampDb(1.5);
      h.controller.setLimiter(false);
      h.controller.setAutoPreamp(false);
      h.controller.setBandDb(2, 6);
      await h.settle();
      expect(h.state.dirty, isTrue);
      final revisionBefore = h.state.revision;
      final configsBefore = h.bridge.configs.length;

      h.controller.resetEqBands();
      expect(h.state.curve.bands, everyElement(0));
      expect(h.state.curve.bassDb, 4.5);
      expect(h.state.curve.trebleDb, -2);
      expect(h.state.curve.stereoWidth, 1.25);
      expect(h.state.curve.preampDb, 1.5);
      expect(h.state.curve.limiter, isFalse);
      expect(h.state.curve.autoPreamp, isFalse);
      expect(h.state.dirty, isTrue);
      expect(h.state.revision, greaterThan(revisionBefore));
      await h.settle();
      expect(h.bridge.configs.length, greaterThan(configsBefore));
      expect(h.bridge.configs.last.curve.bands, everyElement(0));

      // 再点一次重置不应产生新 revision 或重复推送。
      final revisionAfter = h.state.revision;
      h.controller.resetEqBands();
      expect(h.state.revision, revisionAfter);
      h.dispose();
    });

    test('重命名自定义预设：合法名生效，内置重名/同名/空名/超长拒绝', () async {
      final h = _Harness();
      await h.ready();
      h.controller.selectPreset('rock');
      expect(h.controller.saveCustomPreset('我的摇滚'), isNull);
      expect(h.controller.saveCustomPreset('第二个'), isNull);
      final preset = h.state.customPresets.first;
      h.controller.selectPreset(preset.id);
      await h.settle();
      expect(h.state.activePreset?.name, '我的摇滚');

      expect(h.controller.renameCustomPreset(preset.id, '   '), '请输入预设名称');
      expect(
        h.controller.renameCustomPreset(preset.id, '一二三四五六七八九十十一十二'),
        isNotNull,
      );
      expect(h.controller.renameCustomPreset(preset.id, '原声'), isNotNull);
      expect(h.controller.renameCustomPreset(preset.id, '第二个'), isNotNull);
      expect(h.controller.renameCustomPreset('missing', '新名字'), '预设不存在');
      expect(h.state.customPresets.first.name, '我的摇滚');

      expect(h.controller.renameCustomPreset(preset.id, '  私藏摇滚  '), isNull);
      expect(h.state.customPresets.first.name, '私藏摇滚');
      expect(h.state.customPresets.first.id, preset.id);
      expect(h.state.activePreset?.name, '私藏摇滚');
      // 重命名不改曲线与选中态。
      expect(h.state.curve.sameAs(kBuiltInAudioEffectPresets[2].curve), isTrue);
      await h.settle();
      final saved = h.store.values[kAudioEffectsCustomPresetsKey] ?? '';
      expect(saved, contains('私藏摇滚'));
      expect(saved, isNot(contains('我的摇滚')));
      // 改成相同名字（含前后空格）直接成功且不新增条目。
      expect(h.controller.renameCustomPreset(preset.id, '私藏摇滚'), isNull);
      expect(h.state.customPresets.length, 2);
      h.dispose();
    });
  });

  group('音效预设分享格式', () {
    test('编码与解析往返保真，只包含名称与曲线且名称去空白', () {
      final curve = kBuiltInAudioEffectPresets[10].curve.copyWith(
        preampDb: 2.5,
        autoPreamp: false,
        limiter: false,
        stereoWidth: 1.2,
      );
      final text = encodeAudioEffectPresetShare(name: '  我的预设  ', curve: curve);
      final decoded = jsonDecode(text) as Map<String, Object?>;
      expect(decoded['format'], kAudioEffectPresetShareFormat);
      expect(decoded['version'], 1);
      expect(decoded['name'], '我的预设');
      expect(decoded.keys.toSet(), <String>{
        'format',
        'version',
        'name',
        'curve',
      });
      final curveMap = decoded['curve'] as Map<String, Object?>;
      expect(curveMap.keys.toSet(), <String>{
        'preampDb',
        'autoPreamp',
        'bands',
        'bassDb',
        'trebleDb',
        'stereoWidth',
        'limiter',
      });

      final parsed = parseAudioEffectPresetShare(text);
      expect(parsed.isValid, isTrue);
      expect(parsed.error, isNull);
      expect(parsed.draft!.name, '我的预设');
      expect(parsed.draft!.curve.preampDb, 2.5);
      expect(parsed.draft!.curve.autoPreamp, isFalse);
      expect(parsed.draft!.curve.limiter, isFalse);
      expect(parsed.draft!.curve.stereoWidth, 1.2);
      expect(parsed.draft!.curve.bands, curve.normalized().bands);
    });

    test('支持带 BOM 的 JSON 文件文本并规范化轻微多余小数', () {
      final raw = encodeAudioEffectPresetShare(
        name: '暖声备份',
        curve: const AudioEffectCurve(
          bands: <double>[1.234, 0, 0, 0, 0, 0, 0, 0, 0, 0],
          stereoWidth: 1.05,
        ),
      );
      final parsed = parseAudioEffectPresetShare('\uFEFF$raw');
      expect(parsed.isValid, isTrue);
      expect(parsed.draft!.curve.bands[0], 1.2);
    });

    test('解析错误给出具体原因：空内容、坏 JSON、格式/版本不对、缺字段', () {
      expect(parseAudioEffectPresetShare('   ').error, '请粘贴分享文本或选择 .json 文件');
      expect(parseAudioEffectPresetShare('not json').error, '不是有效的预设分享内容');
      expect(parseAudioEffectPresetShare('[]').error, '不是有效的预设分享内容');
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(<String, Object?>{'format': 'x'}),
        ).error,
        '不是可颂音乐音效预设分享内容',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(<String, Object?>{
            'format': kAudioEffectPresetShareFormat,
            'version': 1,
          }),
        ).error,
        '预设数据缺少名称',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(<String, Object?>{
            'format': kAudioEffectPresetShareFormat,
            'version': '1',
          }),
        ).error,
        '预设数据缺少版本信息',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(<String, Object?>{
            'format': kAudioEffectPresetShareFormat,
            'version': 2,
          }),
        ).error,
        '不支持的预设版本',
      );
    });

    test('解析校验名称长度与曲线字段缺失/越界/类型错误', () {
      Map<String, Object?> base([String name = '测试']) => <String, Object?>{
        'format': kAudioEffectPresetShareFormat,
        'version': 1,
        'name': name,
        'curve': const AudioEffectCurve().toJson(),
      };

      expect(
        parseAudioEffectPresetShare(jsonEncode(base('   '))).error,
        '预设名称不能为空',
      );
      expect(
        parseAudioEffectPresetShare(jsonEncode(base('一二三四五六七八九十甲乙丙'))).error,
        '预设名称最多 12 个字符',
      );

      Map<String, Object?> withCurve(
        Map<String, Object?> changes, {
        List<String> remove = const <String>[],
      }) {
        final data = base();
        final curve = Map<String, Object?>.from(
          data['curve']! as Map<String, Object?>,
        )..addAll(changes);
        for (final key in remove) {
          curve.remove(key);
        }
        data['curve'] = curve;
        return data;
      }

      expect(
        parseAudioEffectPresetShare(jsonEncode(base()..['curve'] = 'x')).error,
        '预设曲线数据不完整',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(
            withCurve(<String, Object?>{
              'bands': <double>[0, 0],
            }),
          ),
        ).error,
        '预设曲线需要 10 段均衡数据',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(
            withCurve(<String, Object?>{}, remove: <String>['autoPreamp']),
          ),
        ).error,
        '预设曲线数据不完整',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(withCurve(<String, Object?>{'limiter': 'yes'})),
        ).error,
        '预设曲线数据不完整',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(withCurve(<String, Object?>{'preampDb': '1'})),
        ).error,
        '预设曲线数值无效',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(
            withCurve(<String, Object?>{
              'bands': <Object?>[0, 0, 0, 0, 0, 0, 0, 0, 0, 'x'],
            }),
          ),
        ).error,
        '预设曲线数值无效',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(
            withCurve(<String, Object?>{
              'bands': <double>[13, 0, 0, 0, 0, 0, 0, 0, 0, 0],
            }),
          ),
        ).error,
        '预设曲线数值超出范围',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(withCurve(<String, Object?>{'preampDb': 7})),
        ).error,
        '预设曲线数值超出范围',
      );
      expect(
        parseAudioEffectPresetShare(
          jsonEncode(withCurve(<String, Object?>{'stereoWidth': 1.51})),
        ).error,
        '预设曲线数值超出范围',
      );
      expect(
        parseAudioEffectPresetShare(' ' * (kAudioEffectPresetShareMaxChars + 1))
            .error,
        '请粘贴分享文本或选择 .json 文件',
      );
      final huge =
          '{"format":"$kAudioEffectPresetShareFormat","x":"${'a' * kAudioEffectPresetShareMaxChars}"}';
      expect(parseAudioEffectPresetShare(huge).error, '预设数据过大，无法导入');
    });

    test('导出文件名清洗非法字符、空名兜底并截断 40 个字符', () {
      expect(
        buildAudioEffectPresetExportFileName(' 通勤耳塞 '),
        'kesong-effect-通勤耳塞.json',
      );
      expect(
        buildAudioEffectPresetExportFileName('a/b\\c:d*e?"f<g>h|i'),
        'kesong-effect-a_b_c_d_e_f_g_h_i.json',
      );
      expect(
        buildAudioEffectPresetExportFileName('   '),
        'kesong-effect-preset.json',
      );
      final long = buildAudioEffectPresetExportFileName('一' * 60);
      expect(long, 'kesong-effect-${'一' * 40}.json');
    });
  });

  group('导入自定义预设', () {
    test('导入新预设会选中、持久化并推送原生', () async {
      final h = _Harness();
      await h.ready();
      final curve = kBuiltInAudioEffectPresets[9].curve.copyWith(preampDb: 1.5);
      final revisionBefore = h.state.revision;
      expect(
        h.controller.importCustomPreset(rawName: ' 朋友的电影感 ', curve: curve),
        isNull,
      );
      await h.settle();
      expect(h.state.customPresets.length, 1);
      final imported = h.state.customPresets.single;
      expect(imported.name, '朋友的电影感');
      expect(imported.builtIn, isFalse);
      expect(imported.curve.preampDb, 1.5);
      expect(h.state.activePresetId, imported.id);
      expect(h.state.curve.sameAs(imported.curve), isTrue);
      expect(h.state.dirty, isFalse);
      expect(h.settings.audioEffectPresetId, imported.id);
      expect(h.state.revision, greaterThan(revisionBefore));
      expect(h.bridge.configs.last.curve.preampDb, 1.5);
      expect(h.store.values[kAudioEffectsCustomPresetsKey], contains('朋友的电影感'));

      // 再导入同名（大小写不敏感）会覆盖原条目并保留 id。
      final second = h.controller.importCustomPreset(
        rawName: '朋友的电影感',
        curve: kBuiltInAudioEffectPresets[11].curve,
      );
      expect(second, isNull);
      await h.settle();
      expect(h.state.customPresets.length, 1);
      expect(h.state.customPresets.single.id, imported.id);
      expect(
        h.state.customPresets.single.curve.bands,
        kBuiltInAudioEffectPresets[11].curve.bands,
      );
      expect(h.state.activePresetId, imported.id);

      // 重启后仍能恢复导入的预设。
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(h.store),
          audioEffectsBridgeProvider.overrideWithValue(_FakeBridge()),
          initialAppSettingsProvider.overrideWithValue(h.settings),
        ],
      );
      final controller2 = container.read(
        audioEffectsControllerProvider.notifier,
      );
      await controller2.ready;
      final state2 = container.read(audioEffectsControllerProvider);
      expect(state2.customPresets.single.id, imported.id);
      expect(state2.customPresets.single.name, '朋友的电影感');
      expect(state2.activePresetId, imported.id);
      container.dispose();
      h.dispose();
    });

    test('导入校验空名、超长、内置重名与数量上限', () async {
      final h = _Harness();
      await h.ready();
      const curve = AudioEffectCurve();
      expect(
        h.controller.importCustomPreset(rawName: ' ', curve: curve),
        '请输入预设名称',
      );
      expect(
        h.controller.importCustomPreset(rawName: '一二三四五六七八九十甲乙丙', curve: curve),
        '预设名称最多 12 个字符',
      );
      expect(
        h.controller.importCustomPreset(rawName: '清澈人声', curve: curve),
        '名称与内置预设重复',
      );
      expect(
        h.controller.importCustomPreset(rawName: 'ACG', curve: curve),
        '名称与内置预设重复',
      );
      for (var i = 1; i <= 20; i += 1) {
        expect(
          h.controller.importCustomPreset(rawName: '导入$i', curve: curve),
          isNull,
        );
      }
      expect(h.state.customPresets.length, 20);
      expect(
        h.controller.importCustomPreset(rawName: '第21个', curve: curve),
        '最多保存 20 个自定义预设',
      );
      // 已达上限时仍允许覆盖同名现有预设。
      expect(
        h.controller.importCustomPreset(
          rawName: '导入1',
          curve: kBuiltInAudioEffectPresets[1].curve,
        ),
        isNull,
      );
      expect(h.state.customPresets.length, 20);
      expect(
        h.state.customPresets.first.curve.bands,
        kBuiltInAudioEffectPresets[1].curve.bands,
      );
      await h.settle();
      h.dispose();
    });
  });
}
