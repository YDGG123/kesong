import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/manager/bundled_plugins.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/plugin_test_support.dart' hide MemoryKeyValueStore;

PluginActivation _activation(String id) => PluginActivation(
  sources: <RegisteredSource>[
    RegisteredSource(
      id: id,
      capabilities: const <String, RegisteredCapability>{
        'search@1': RegisteredCapability(
          methods: <String>{'searchSongs'},
          constants: <String, Object?>{},
        ),
        'playback.audio@1': RegisteredCapability(
          methods: <String>{'getAudioSource'},
          constants: <String, Object?>{'foreignSongs': false},
        ),
        'lyrics@1': RegisteredCapability(
          methods: <String>{'getLyrics'},
          constants: <String, Object?>{},
        ),
      },
    ),
  ],
);

class _Harness {
  _Harness() {
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
        pluginStorageFsProvider.overrideWithValue(MemoryPluginStorageFs()),
        pluginSecretsStoreProvider.overrideWithValue(MemoryPluginSecrets()),
        pluginDeviceInfoProvider.overrideWithValue(
          const PluginDeviceInfo(
            platform: 'android',
            osVersion: '15',
            language: 'zh-Hans',
            appVersion: '1.0.3',
          ),
        ),
        pluginRuntimeFactoryProvider.overrideWithValue(() {
          return FakePluginRuntime(activation: _activation('hello-music'));
        }),
        pluginHttpTransportProvider.overrideWithValue(_UnusedTransport()),
        pluginLogSinkProvider.overrideWithValue((_, _, _) {}),
      ],
    );
    subscriber = container.listen(pluginManagerProvider, (_, _) {});
  }

  late final ProviderContainer container;
  late final ProviderSubscription<PluginManagerState> subscriber;

  PluginManagerNotifier get manager =>
      container.read(pluginManagerProvider.notifier);

  PluginManagerState get state => container.read(pluginManagerProvider);

  void dispose() {
    subscriber.close();
    container.dispose();
  }
}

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
    throw StateError('测试不应发起真实网络请求：$method $url');
  }
}

Uint8List _bytes(String version) => packTestPlugin(
  samplePluginFiles(
    manifest: sampleManifestMap(version: version),
    code: 'module.exports.activate = function (host) {};',
  ),
);

void main() {
  group('内置官方插件自动安装', () {
    test('首次启动：验签安装并自动启用，来源标记为内置', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await installBundledOfficialPlugins(
        h.manager,
        (asset) async => _bytes('1.0.0'),
        assets: const <String>['assets/plugins/test-1.0.0.mplugin'],
      );

      final entry = h.state.entry('hello-music');
      expect(entry, isNotNull);
      expect(entry!.record.version, '1.0.0');
      expect(entry.record.enabled, isTrue);
      expect(entry.record.origin.type, 'bundled');
      expect(entry.record.origin.label, '内置');
      expect(entry.status, PluginStatus.running);
    });

    test('已安装同版本且被用户停用：保留用户状态，不强制启用', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      final staged = await h.manager.stageFromBytes(_bytes('1.0.0'));
      await h.manager.installStaged(staged);
      expect(h.state.entry('hello-music')!.record.enabled, isFalse);

      await installBundledOfficialPlugins(
        h.manager,
        (asset) async => _bytes('1.0.0'),
        assets: const <String>['assets/plugins/test-1.0.0.mplugin'],
      );

      final entry = h.state.entry('hello-music')!;
      expect(entry.record.version, '1.0.0');
      expect(entry.record.enabled, isFalse);
      expect(entry.record.origin.type, 'file');
      expect(entry.status, PluginStatus.disabled);
    });

    test('已安装旧版本且处于启用：更新到内置版本并继续运行', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      final staged = await h.manager.stageFromBytes(_bytes('1.0.0'));
      await h.manager.installStaged(staged);
      await h.manager.enablePlugin('hello-music');
      expect(h.state.entry('hello-music')!.record.version, '1.0.0');

      await installBundledOfficialPlugins(
        h.manager,
        (asset) async => _bytes('1.0.1'),
        assets: const <String>['assets/plugins/test-1.0.1.mplugin'],
      );

      final entry = h.state.entry('hello-music')!;
      expect(entry.record.version, '1.0.1');
      expect(entry.record.enabled, isTrue);
      expect(entry.record.origin.type, 'bundled');
      expect(entry.status, PluginStatus.running);
    });

    test('资源缺失或损坏包：跳过且不影响后面的内置插件', () async {
      final h = _Harness();
      addTearDown(h.dispose);

      await installBundledOfficialPlugins(
        h.manager,
        (asset) async {
          if (asset.contains('missing')) return null;
          if (asset.contains('broken')) return Uint8List.fromList(<int>[1, 2]);
          return _bytes('1.0.0');
        },
        assets: const <String>[
          'assets/plugins/missing.mplugin',
          'assets/plugins/broken.mplugin',
          'assets/plugins/good.mplugin',
        ],
      );

      final entry = h.state.entry('hello-music');
      expect(entry, isNotNull);
      expect(entry!.record.version, '1.0.0');
      expect(entry.status, PluginStatus.running);
    });
  });
}
