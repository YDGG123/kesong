import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart'
    show keyValueStoreProvider;
import 'package:kesong/features/audio_effects/audio_effect_autoeq.dart';
import 'package:kesong/features/audio_effects/audio_effect_plugin_data.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_record.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/plugin_test_support.dart';

Map<String, dynamic> _pureManifest({Map<String, dynamic>? overrides}) {
  final map = <String, dynamic>{
    'plugin': 1,
    'id': 'autoeq-extended',
    'name': 'AutoEq 扩展包',
    'version': '1.2.0',
    'author': '可颂实验室',
    'description': '为音效页补充更多耳机 AutoEq 校正与预设包。',
    'permissions': <String>[],
    'hosts': <String>[],
    'capabilities': <String>[kHostCapabilityPlaybackEffectsV1],
    'effects': {'data': 'effects.json'},
  };
  if (overrides != null) map.addAll(overrides);
  return map;
}

Map<String, Object?> _effectsPayload() => <String, Object?>{
  'format': kAudioEffectPluginDataFormat,
  'version': kAudioEffectPluginDataVersion,
  'presets': [
    {
      'pack': '音乐工作室包',
      'items': [
        {
          'name': '深夜人声',
          'curve': {
            'preampDb': 0,
            'autoPreamp': true,
            'bands': List<num>.filled(10, 0),
            'bassDb': 0,
            'trebleDb': 0,
            'stereoWidth': 1,
            'limiter': true,
          },
        },
      ],
    },
  ],
  'headphoneCorrections': [
    {
      'id': 'hifiman-edition-xs',
      'name': 'HiFiMAN Edition XS',
      'brand': 'HiFiMAN',
      'type': 'over-ear',
      'preampDb': -6.7,
      'filters': [
        {'type': 'LSC', 'fcHz': 105, 'gainDb': 4, 'q': 0.71},
        {'type': 'PK', 'fcHz': 1800, 'gainDb': -2, 'q': 1.4},
        {'type': 'HSC', 'fcHz': 10000, 'gainDb': -1, 'q': 0.71},
      ],
    },
  ],
};

Map<String, String> _purePluginFiles({
  Object? payload,
  Map<String, dynamic>? manifest,
}) {
  return <String, String>{
    'plugin.json': jsonEncode(manifest ?? _pureManifest()),
    'effects.json': jsonEncode(payload ?? _effectsPayload()),
  };
}

Matcher _throwsPlugin(String code) =>
    throwsA(isA<PluginException>().having((e) => e.code, 'code', code));

class _UnusedTransport implements PluginHttpTransport {
  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) {
    throw StateError('音效数据插件不应发起网络请求：$method $url');
  }
}

class _Harness {
  _Harness({MemoryKeyValueStore? kvOverride, MemoryPluginStorageFs? fsOverride})
    : kv = kvOverride ?? MemoryKeyValueStore(),
      fs = fsOverride ?? MemoryPluginStorageFs() {
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        pluginStorageFsProvider.overrideWithValue(fs),
        pluginSecretsStoreProvider.overrideWithValue(MemoryPluginSecrets()),
        pluginDeviceInfoProvider.overrideWithValue(
          const PluginDeviceInfo(
            platform: 'android',
            osVersion: '15',
            language: 'zh-Hans',
            appVersion: '1.0.15',
          ),
        ),
        pluginRuntimeFactoryProvider.overrideWithValue(() {
          runtimeCreates += 1;
          return FakePluginRuntime(
            activation: const PluginActivation(sources: []),
          );
        }),
        pluginHttpTransportProvider.overrideWithValue(_UnusedTransport()),
        pluginToastSinkProvider.overrideWithValue((_, _) {}),
        pluginLogSinkProvider.overrideWithValue((_, _, _) {}),
      ],
    );
    subscriber = container.listen(pluginManagerProvider, (_, _) {});
  }

  final MemoryKeyValueStore kv;
  final MemoryPluginStorageFs fs;
  var runtimeCreates = 0;
  late final ProviderContainer container;
  late final ProviderSubscription<PluginManagerState> subscriber;

  PluginManagerNotifier get manager =>
      container.read(pluginManagerProvider.notifier);
  PluginManagerState get state => container.read(pluginManagerProvider);

  Future<InstalledPluginRecord> installFiles(Map<String, String> files) async {
    final staged = await manager.stageFromBytes(packTestPlugin(files));
    return manager.installStaged(staged);
  }

  void dispose() {
    subscriber.close();
    container.dispose();
  }
}

void main() {
  group('PluginManifest playback.effects@1 契约', () {
    test('纯音效数据插件可省略 main 与 sources，标记为纯数据插件', () {
      final manifest = PluginManifest.parse(_pureManifest());
      expect(manifest.main, isNull);
      expect(manifest.sources, isEmpty);
      expect(manifest.capabilities, <String>[kHostCapabilityPlaybackEffectsV1]);
      expect(manifest.effectsDataPath, 'effects.json');
      expect(manifest.hasPlaybackEffectsCapability, isTrue);
      expect(manifest.isPureEffectsDataPlugin, isTrue);
      expect(manifest.permissions, isEmpty);
      expect(manifest.hosts, isEmpty);
    });

    test('纯数据插件允许显式空 sources，也允许附带 main', () {
      final manifest = PluginManifest.parse(
        _pureManifest(overrides: {'sources': <Object?>[], 'main': 'index.js'}),
      );
      expect(manifest.isPureEffectsDataPlugin, isTrue);
      expect(manifest.main, 'index.js');
    });

    test('混合插件可同时有 sources 与播放音效数据能力', () {
      final manifest = PluginManifest.parse(<String, dynamic>{
        ...sampleManifestMap(),
        'capabilities': <String>[kHostCapabilityPlaybackEffectsV1],
        'effects': {'data': 'data/effects.json'},
      });
      expect(manifest.isPureEffectsDataPlugin, isFalse);
      expect(manifest.hasPlaybackEffectsCapability, isTrue);
      expect(manifest.main, 'index.js');
      expect(manifest.effectsDataPath, 'data/effects.json');
      expect(manifest.sources, hasLength(1));
    });

    test('纯数据插件声明 permissions / hosts / secrets / lx 会被拒', () {
      expect(
        () => PluginManifest.parse(
          _pureManifest(
            overrides: {
              'permissions': ['net'],
              'hosts': ['api.example.com'],
            },
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(
            overrides: {
              'hosts': ['api.example.com'],
            },
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(
            overrides: {
              'permissions': ['secrets'],
              'secrets': ['token'],
            },
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(overrides: {'kind': kLxScriptKind}),
        ),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('声明能力但缺 effects.data / 路径非法被拒', () {
      expect(
        () => PluginManifest.parse(_pureManifest(overrides: {'effects': null})),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(
            overrides: {
              'effects': {'data': '../escape.json'},
            },
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(
            overrides: {
              'effects': {'data': 'effects.txt'},
            },
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(overrides: {'effects': 'effects.json'}),
        ),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('未声明 capabilities 却写 effects、source 级声明能力、未知能力被拒', () {
      expect(
        () => PluginManifest.parse(
          sampleManifestMap()
            ..remove('main')
            ..['effects'] = {'data': 'effects.json'},
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(
            sources: [
              {
                'id': 'hello-music',
                'name': '测试源',
                'requires': ['playback.effects@1'],
              },
            ],
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(
            overrides: {
              'capabilities': ['playback.effects@2'],
            },
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(
            overrides: {
              'capabilities': [kHostCapabilityPlaybackEffectsV1],
            },
          ),
          hostCapabilities: kHostCapabilitiesMa,
        ),
        _throwsPlugin('unsupported-capability'),
      );
      expect(
        () => PluginManifest.parse(
          _pureManifest(
            overrides: {
              'capabilities': [
                kHostCapabilityPlaybackEffectsV1,
                kHostCapabilityPlaybackEffectsV1,
              ],
            },
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('审批快照记录顶层 capabilities，新增能力会触发完整确认', () {
      final old = PluginManifest.parse(sampleManifestMap());
      final snapshot = PluginApprovalSnapshot.fromManifest(old);
      expect(snapshot.capabilities, isEmpty);
      final legacy = Map<String, dynamic>.from(snapshot.toJson())
        ..remove('capabilities');
      expect(PluginApprovalSnapshot.fromJson(legacy).capabilities, isEmpty);

      final dataManifest = PluginManifest.parse(_pureManifest());
      final dataSnapshot = PluginApprovalSnapshot.fromManifest(dataManifest);
      expect(dataSnapshot.capabilities, <String>[
        kHostCapabilityPlaybackEffectsV1,
      ]);
      final change = PluginApprovalChange.assess(
        approved: PluginApprovalSnapshot.fromManifest(old),
        next: PluginManifest.parse(<String, dynamic>{
          ...sampleManifestMap(),
          'capabilities': <String>[kHostCapabilityPlaybackEffectsV1],
          'effects': {'data': 'effects.json'},
        }),
        fromVersion: '1.0.0',
      );
      expect(change.addedCapabilities, <String>[
        kHostCapabilityPlaybackEffectsV1,
      ]);
      expect(change.requiresFullConfirm, isTrue);
    });
  });

  group('音效数据插件安装与启停', () {
    test('纯数据插件安装、启用、停用、卸载全流程不创建 JS 运行时', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final record = await h.installFiles(_purePluginFiles());
      expect(record.id, 'autoeq-extended');
      expect(record.enabled, isFalse);
      expect(record.starting, isFalse);
      expect(record.approved.capabilities, <String>[
        kHostCapabilityPlaybackEffectsV1,
      ]);
      expect(record.approved.requires, isEmpty);

      await h.manager.enablePlugin(record.id);
      expect(h.runtimeCreates, 0);
      expect(h.state.entry(record.id)!.status, PluginStatus.running);
      final data = h.state.effectsData['autoeq-extended'];
      expect(data, isNotNull);
      expect(data!.presetCount, 1);
      expect(data.corrections, hasLength(1));
      expect(
        data.corrections.single.source,
        AudioEffectCorrectionSource.plugin,
      );
      expect(h.state.entry(record.id)!.record.enabled, isTrue);

      await h.manager.disablePlugin(record.id);
      expect(h.state.effectsData, isEmpty);
      expect(h.state.entry(record.id)!.status, PluginStatus.disabled);
      expect(h.runtimeCreates, 0);

      await h.manager.enablePlugin(record.id);
      expect(h.state.effectsData, hasLength(1));
      await h.manager.uninstallPlugin(record.id);
      expect(h.state.effectsData, isEmpty);
      expect(h.state.entry(record.id), isNull);
    });

    test('数据内容非法：可安装，但启用时报具体原因且不暴露数据', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final record = await h.installFiles(
        _purePluginFiles(payload: {'format': 'bad'}),
      );
      expect(record.enabled, isFalse);
      await h.manager.enablePlugin(record.id);
      final entry = h.state.entry(record.id)!;
      expect(entry.status, PluginStatus.error);
      expect(entry.error, contains('不是可颂音乐插件音效格式'));
      expect(entry.record.enabled, isFalse);
      expect(h.state.effectsData, isEmpty);
      expect(h.runtimeCreates, 0);
    });

    test('数据文件不存在或超限：安装阶段直接拒绝', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final missingFiles = _purePluginFiles()..remove('effects.json');
      await expectLater(
        h.manager.stageFromBytes(packTestPlugin(missingFiles)),
        _throwsPlugin('invalid-package'),
      );
      final huge = _purePluginFiles(
        payload: _effectsPayload()
          ..['padding'] = 'x' * kAudioEffectPluginDataMaxBytes,
      );
      await expectLater(
        h.manager.stageFromBytes(packTestPlugin(huge)),
        _throwsPlugin('invalid-package'),
      );
    });

    test('启动恢复时自动加载已启用的音效数据插件', () async {
      final sharedKv = MemoryKeyValueStore();
      final sharedFs = MemoryPluginStorageFs();
      final h1 = _HarnessWithStorage(kv: sharedKv, fs: sharedFs);
      final record = await h1.harness.installFiles(_purePluginFiles());
      await h1.harness.manager.enablePlugin(record.id);
      expect(h1.harness.state.effectsData, hasLength(1));
      h1.dispose();

      final h2 = _HarnessWithStorage(kv: sharedKv, fs: sharedFs);
      addTearDown(h2.dispose);
      await h2.harness.manager.bootstrap();
      expect(h2.harness.runtimeCreates, 0);
      expect(h2.harness.state.effectsData['autoeq-extended'], isNotNull);
      final entry = h2.harness.state.entry(record.id)!;
      expect(entry.status, PluginStatus.running);
    });
  });
}

class _HarnessWithStorage {
  _HarnessWithStorage({
    required MemoryKeyValueStore kv,
    required MemoryPluginStorageFs fs,
  }) : harness = _Harness(kvOverride: kv, fsOverride: fs);

  final _Harness harness;

  void dispose() => harness.dispose();
}
