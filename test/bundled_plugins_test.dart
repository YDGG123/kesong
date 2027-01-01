import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/manager/bundled_plugins.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_record.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';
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
  _Harness({MemoryKeyValueStore? kv, MemoryPluginStorageFs? fs}) {
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv ?? MemoryKeyValueStore()),
        pluginStorageFsProvider.overrideWithValue(
          fs ?? MemoryPluginStorageFs(),
        ),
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
    test('内置官方插件资源齐全且全部通过官方验签', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const expected = <String, String>{
        'kesong-qq': '1.5.7',
        'kesong-netease': '0.8.3',
        'kesong-qqbackup': '1.0.0',
        'kesong-kugou': '1.3.4',
        'kesong-jbsou': '1.0.3',
        'kesong-buguyy': '1.0.2',
        'kesong-mitu': '1.0.3',
      };
      expect(kBundledOfficialPluginAssets, hasLength(expected.length));
      final seen = <String>{};
      for (final asset in kBundledOfficialPluginAssets) {
        final data = await rootBundle.load(asset);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final pkg = parsePluginPackage(bytes);
        final manifest = PluginManifest.parse(
          pkg.manifestJson,
          allowReservedSourceIds: true,
        );
        final signature = PluginSignatureFile.parseBytes(
          pkg.files[kPluginSignatureFileName]!,
        );
        expect(signature.signer.isOfficial, isTrue, reason: asset);
        await signature.verifyAgainstDigest(contentDigestFromFiles(pkg.files));
        expect(expected[manifest.id], manifest.version, reason: asset);
        seen.add(manifest.id);
      }
      expect(seen, expected.keys.toSet());
    });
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

    test('升级启动时自动卸载旧的内置酷我/海棠插件，非内置来源保留', () async {
      for (final retiredId in <String>[
        'kesong-kuwo',
        'kesong-haitang',
        'kesong-vkeys',
      ]) {
        final bytes = packTestPlugin(
          samplePluginFiles(
            manifest: sampleManifestMap(id: retiredId, version: '1.0.1'),
          ),
        );

        Future<void> install({
          required MemoryKeyValueStore kv,
          required MemoryPluginStorageFs fs,
          required PluginOrigin origin,
        }) async {
          final h = _Harness(kv: kv, fs: fs);
          final staged = await h.manager.stageFromBytes(bytes);
          await h.manager.installStaged(staged, origin: origin);
          await h.manager.enablePlugin(retiredId);
          expect(h.state.entry(retiredId), isNotNull);
          h.dispose();
        }

        final bundledKv = MemoryKeyValueStore();
        final bundledFs = MemoryPluginStorageFs();
        await install(
          kv: bundledKv,
          fs: bundledFs,
          origin: const PluginOrigin.bundled(),
        );
        final bundledReload = _Harness(kv: bundledKv, fs: bundledFs);
        await bundledReload.manager.bootstrap();
        expect(
          bundledReload.state.entry(retiredId),
          isNull,
          reason: '$retiredId bundled 旧安装应在 bootstrap 清掉',
        );
        bundledReload.dispose();

        final fileKv = MemoryKeyValueStore();
        final fileFs = MemoryPluginStorageFs();
        await install(
          kv: fileKv,
          fs: fileFs,
          origin: const PluginOrigin.file(),
        );
        final fileReload = _Harness(kv: fileKv, fs: fileFs);
        await fileReload.manager.bootstrap();
        expect(
          fileReload.state.entry(retiredId),
          isNotNull,
          reason: '$retiredId 手动安装的不应被退休清理误删',
        );
        fileReload.dispose();
      }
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
