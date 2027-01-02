import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/app_info.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/settings/settings_page.dart';
import 'package:kesong/features/update/update_bridge.dart';
import 'package:kesong/features/update/update_controller.dart';
import 'package:kesong/features/update/update_config.dart';
import 'package:kesong/features/update/update_format.dart';
import 'package:kesong/features/update/update_manifest.dart';
import 'package:kesong/features/update/update_meta.dart';
import 'package:kesong/features/update/update_network.dart';

typedef _DownloadHandler = Future<void> Function(
  Uri uri,
  File target,
  UpdateProgressCallback onProgress,
  bool Function() isCancelled,
  int? expectedTotal,
);

class _FakeNetwork implements UpdateNetwork {
  String manifestText = '';
  Object? fetchError;
  final Map<String, Object> fetchErrorsByUri = <String, Object>{};
  final Map<String, String> manifestByUri = <String, String>{};
  final List<Uri> fetchUris = <Uri>[];
  Completer<void>? fetchGate;
  _DownloadHandler? downloadHandler;
  int fetchCalls = 0;
  int downloadCalls = 0;
  final List<Uri> downloadUris = <Uri>[];

  @override
  Future<String> fetchText(Uri uri) async {
    fetchCalls++;
    fetchUris.add(uri);
    final gate = fetchGate;
    if (gate != null) await gate.future;
    final perUriError = fetchErrorsByUri[uri.toString()];
    if (perUriError != null) throw perUriError;
    final perUriText = manifestByUri[uri.toString()];
    if (perUriText != null) return perUriText;
    final error = fetchError;
    if (error != null) throw error;
    return manifestText;
  }

  @override
  Future<void> download(
    Uri uri,
    File target, {
    required UpdateProgressCallback onProgress,
    required bool Function() isCancelled,
    int? expectedTotal,
  }) async {
    downloadCalls++;
    downloadUris.add(uri);
    final handler = downloadHandler;
    if (handler != null) {
      await handler(uri, target, onProgress, isCancelled, expectedTotal);
      return;
    }
    final bytes = Uint8List.fromList(utf8.encode('default-package-bytes'));
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes);
    onProgress(bytes.length, bytes.length);
  }
}

class _FakeBridge implements UpdateBridge {
  AppVersion version = const AppVersion(version: '1.0.0', build: 2);
  final List<String> calls = <String>[];
  String? sharedPath;
  String? sharedName;
  String? installedPath;
  Object? shareError;
  Object? installError;
  Object? settingsError;
  int versionCalls = 0;
  int permissionSettingsCalls = 0;
  String? abi;
  int abiCalls = 0;

  @override
  Future<AppVersion> currentVersion() async {
    versionCalls++;
    return version;
  }

  @override
  Future<String?> currentAbi() async {
    abiCalls++;
    return abi;
  }

  @override
  Future<void> shareFile(String path, {String? name}) async {
    calls.add('share:$path');
    final error = shareError;
    if (error != null) throw error;
    sharedPath = path;
    sharedName = name;
  }

  @override
  Future<void> installApk(String path) async {
    calls.add('install:$path');
    final error = installError;
    if (error != null) throw error;
    installedPath = path;
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    calls.add('permission-settings');
    permissionSettingsCalls++;
    final error = settingsError;
    if (error != null) throw error;
  }
}

String _manifestText({
  String version = '2.1.0',
  int? build = 2,
  String notes = '新增应用内更新。\n修复若干问题。',
  String? publishedAt = '2026-12-18',
  Object? ios,
  Object? android,
  List<Map<String, Object?>> history = const <Map<String, Object?>>[],
  bool includeIos = true,
  bool includeAndroid = true,
}) {
  final map = <String, Object?>{'version': version, 'notes': notes};
  if (build != null) map['build'] = build;
  if (publishedAt != null) map['publishedAt'] = publishedAt;
  if (includeIos) {
    map['ios'] =
        ios ??
        <String, Object?>{
          'url': 'https://example.com/downloads/可颂-$version.ipa',
        };
  }
  if (includeAndroid) {
    map['android'] =
        android ??
        <String, Object?>{
          'url': 'https://example.com/downloads/可颂-$version.apk',
        };
  }
  if (history.isNotEmpty) map['history'] = history;
  return jsonEncode(map);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('版本比较与体积格式化', () {
    test('语义化版本按数字段比较', () {
      expect(compareVersionNames('2.1.0', '2.0.9'), greaterThan(0));
      expect(compareVersionNames('2.0.0', '2.0.0'), 0);
      expect(compareVersionNames('v2.0.0', '2.0.0'), 0);
      expect(compareVersionNames('2.0.0', '2.0.0.1'), lessThan(0));
      expect(compareVersionNames('2.0.0+2', '2.0.0+1'), 0);
      expect(compareVersionNames('2.1.0-beta', '2.1.0'), 0);
      expect(normalizeVersionName(' V2.3.4 '), '2.3.4');
      expect(normalizeVersionName('   '), '');
    });

    test('同名版本用构建号决定是否更新', () {
      const current = AppVersion(version: '2.0.0', build: 1);
      expect(
        isRemoteVersionNewer(
          remoteVersion: '2.0.0',
          remoteBuild: 2,
          current: current,
        ),
        isTrue,
      );
      expect(
        isRemoteVersionNewer(
          remoteVersion: '2.0.0',
          remoteBuild: 1,
          current: current,
        ),
        isFalse,
      );
      expect(
        isRemoteVersionNewer(
          remoteVersion: '2.0.0',
          remoteBuild: 0,
          current: current,
        ),
        isFalse,
      );
      expect(
        isRemoteVersionNewer(
          remoteVersion: '1.9.9',
          remoteBuild: 99,
          current: current,
        ),
        isFalse,
      );
    });

    test('体积文案覆盖 B / KB / MB / GB 和未知', () {
      expect(formatUpdateBytes(null), '大小未知');
      expect(formatUpdateBytes(0), '大小未知');
      expect(formatUpdateBytes(512), '512 B');
      expect(formatUpdateBytes(1536), '1.5 KB');
      expect(formatUpdateBytes(13 * 1024 * 1024), '13.0 MB');
      expect(formatUpdateBytes(2 * 1024 * 1024 * 1024), '2.00 GB');
    });
  });

  group('更新清单解析', () {
    test('解析完整清单、历史版本与平台安装包', () {
      final manifest = UpdateManifest.parse(
        _manifestText(
          version: 'v2.2.0',
          build: 7,
          notes: '最新版说明',
          ios: <String, Object?>{
            'url': 'https://cdn.example.com/app.ipa',
            'sha256': 'ABCDEF${'0' * 58}',
            'size': 12345,
          },
          android: <String, Object?>{
            'url': 'https://cdn.example.com/app.apk',
            'fileName': '可颂-2.2.0.apk',
          },
          history: <Map<String, Object?>>[
            <String, Object?>{'version': '2.1.0', 'notes': '上一版'},
            <String, Object?>{'version': '', 'notes': '应忽略'},
          ],
        ),
      );
      expect(manifest.version, '2.2.0');
      expect(manifest.build, 7);
      expect(manifest.notes, '最新版说明');
      expect(manifest.publishedAt, '2026-12-18');
      expect(manifest.ios!.sha256, 'abcdef${'0' * 58}');
      expect(manifest.ios!.size, 12345);
      expect(manifest.android!.fileName, '可颂-2.2.0.apk');
      expect(manifest.history, hasLength(1));
      expect(manifest.history.first.version, '2.1.0');
      expect(manifest.artifactFor(UpdatePlatform.ios), same(manifest.ios));
      expect(
        manifest.artifactFor(UpdatePlatform.android),
        same(manifest.android),
      );
    });

    test('Android 分 ABI 清单：按已安装包 ABI 选包，并兼容别名与通用包回退', () {
      final manifest = UpdateManifest.parse(
        jsonEncode(<String, Object?>{
          'version': '2.1.0',
          'build': 3,
          'notes': '分架构更新',
          'android': <String, Object?>{
            'arm64-v8a': <String, Object?>{
              'url': 'https://cdn.example.com/kesong-arm64.apk',
              'size': 21000000,
            },
            'armv7': <String, Object?>{
              'url': 'https://cdn.example.com/kesong-v7a.apk',
              'fileName': '可颂-2.1.0-v7a.apk',
            },
            'universal': <String, Object?>{
              'url': 'https://cdn.example.com/kesong-universal.apk',
            },
          },
        }),
      );
      expect(
        manifest.androidAbis.keys,
        containsAll(<String>['arm64-v8a', 'armeabi-v7a']),
      );
      expect(manifest.android!.url, contains('universal'));
      expect(
        manifest.artifactFor(UpdatePlatform.android, abi: 'arm64-v8a')!.url,
        contains('arm64'),
      );
      expect(
        manifest
            .artifactFor(UpdatePlatform.android, abi: 'armeabi-v7a')!
            .fileName,
        '可颂-2.1.0-v7a.apk',
      );
      expect(
        manifest.artifactFor(UpdatePlatform.android, abi: 'x86_64')!.url,
        contains('universal'),
      );
      expect(
        manifest.artifactFor(UpdatePlatform.android, abi: null)!.url,
        contains('universal'),
      );
      expect(normalizeAndroidAbi(' ARM64 '), 'arm64-v8a');
      expect(normalizeAndroidAbi('armeabi-v7a'), 'armeabi-v7a');
      expect(normalizeAndroidAbi('unknown'), isNull);
    });

    test('只有分 ABI 包且当前 ABI 无匹配时返回空，不误下其他架构包', () {
      final manifest = UpdateManifest.parse(
        jsonEncode(<String, Object?>{
          'version': '2.1.0',
          'notes': '仅 arm64',
          'android': <String, Object?>{
            'arm64-v8a': <String, Object?>{
              'url': 'https://cdn.example.com/kesong-arm64.apk',
            },
          },
        }),
      );
      expect(
        manifest.artifactFor(UpdatePlatform.android, abi: 'armeabi-v7a'),
        isNull,
      );
      expect(
        manifest.artifactFor(UpdatePlatform.android, abi: 'arm64-v8a'),
        isNotNull,
      );
    });

    test('缺版本号、格式错误、无安装包时给出可读错误', () {
      expect(
        () => UpdateManifest.parse('{not json'),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('格式不对'),
          ),
        ),
      );
      expect(
        () => UpdateManifest.parse(jsonEncode(<String, Object?>{'ios': {}})),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('版本号'),
          ),
        ),
      );
      expect(
        () => UpdateManifest.parse(
          jsonEncode(<String, Object?>{'version': '2.1.0'}),
        ),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('没有可用'),
          ),
        ),
      );
    });

    test('安装包地址、校验值和缺失字段逐项校验', () {
      expect(
        () => UpdateArtifact.fromJson(<String, Object?>{
          'url': 'ftp://x/a.apk',
        }, 'Android'),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('地址无效'),
          ),
        ),
      );
      expect(
        () => UpdateArtifact.fromJson(<String, Object?>{
          'url': 'https://x/a.apk',
          'sha256': 'abc',
        }, 'Android'),
        throwsA(
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('校验值'),
          ),
        ),
      );
      expect(
        () => UpdateArtifact.fromJson(<String, Object?>{'url': ''}, 'iOS'),
        throwsA(isA<UpdateException>()),
      );
    });

    test('安装包文件名取 URL 末段并清理危险字符，缺失时按平台兜底', () {
      final fromUrl = UpdateArtifact(
        url: 'https://example.com/a/%E5%8F%AF%E9%A2%82-2.1.0.apk?x=1',
      );
      expect(
        updateArtifactFileName(
          artifact: fromUrl,
          platform: UpdatePlatform.android,
          version: '2.1.0',
        ),
        '可颂-2.1.0.apk',
      );
      final unsafe = UpdateArtifact(
        url: 'https://example.com/a/bad%3Aname.ipa',
      );
      expect(
        updateArtifactFileName(
          artifact: unsafe,
          platform: UpdatePlatform.ios,
          version: '2.1.0',
        ),
        'badname.ipa',
      );
      final empty = UpdateArtifact(url: 'https://example.com/');
      expect(
        updateArtifactFileName(
          artifact: empty,
          platform: UpdatePlatform.ios,
          version: '2.1.0',
        ),
        '可颂音乐-2.1.0.ipa',
      );
      final named = UpdateArtifact(
        url: 'https://example.com/download?id=1',
        fileName: '自定义包',
      );
      expect(
        updateArtifactFileName(
          artifact: named,
          platform: UpdatePlatform.android,
          version: '2.1.0',
        ),
        '自定义包.apk',
      );
    });
    test('镜像地址：保留去重后的合法 http/https 镜像，非法项忽略', () {
      final manifest = UpdateManifest.parse(
        _manifestText(
          android: <String, Object?>{
            'url': 'https://gitee.com/DsgGyida/kesong/releases/download/v1.0.0/kesong-1.0.0-arm64-v8a.apk',
            'mirrors': <Object?>[
              'https://github.com/YDGG123/kesong/releases/download/v1.0.0/kesong-1.0.0-arm64-v8a.apk',
              'https://github.com/YDGG123/kesong/releases/download/v1.0.0/kesong-1.0.0-arm64-v8a.apk',
              'https://gitee.com/DsgGyida/kesong/releases/download/v1.0.0/kesong-1.0.0-arm64-v8a.apk',
              'not a url',
              'ftp://mirror.example/app.apk',
              '',
              123,
            ],
          },
        ),
      );
      final artifact = manifest.artifactFor(UpdatePlatform.android)!;
      expect(artifact.downloadUris.map((u) => u.toString()).toList(), <String>[
        'https://gitee.com/DsgGyida/kesong/releases/download/v1.0.0/kesong-1.0.0-arm64-v8a.apk',
        'https://github.com/YDGG123/kesong/releases/download/v1.0.0/kesong-1.0.0-arm64-v8a.apk',
      ]);
      final plain = UpdateManifest.parse(_manifestText());
      expect(
        plain.artifactFor(UpdatePlatform.android)!.downloadUris,
        hasLength(1),
      );
    });
  });

  group('更新清单地址配置', () {
    test('默认配置：Gitee 主清单 + GitHub 回退清单', () {
      final uris = parseUpdateManifestUris(kUpdateManifestUrlsRaw);
      expect(uris.map((u) => u.toString()).toList(), <String>[
        'https://gitee.com/DsgGyida/kesong/raw/main/update.json',
        'https://raw.githubusercontent.com/YDGG123/kesong/main/update.json',
      ]);
    });

    test('正式通道与开发通道清单互相隔离，正式包不会读到开发仓库', () {
      final release = parseUpdateManifestUris(kReleaseUpdateManifestUrlsRaw)
          .map((u) => u.toString())
          .toList();
      expect(release, <String>[
        'https://gitee.com/DsgGyida/kesong/raw/main/update.json',
        'https://raw.githubusercontent.com/YDGG123/kesong/main/update.json',
      ]);
      expect(release.any((u) => u.contains('kesong-dev')), isFalse);
      final dev = parseUpdateManifestUris(kDevUpdateManifestUrlsRaw)
          .map((u) => u.toString())
          .toList();
      expect(dev, <String>[
        'https://gitee.com/DsgGyida/kesong-dev/raw/master/update-dev.json',
      ]);
      expect(kIsDevUpdateChannel, isFalse);
    });

    test('逗号分隔多个地址：去空白、去重、忽略非法项，空串得到空列表', () {
      final uris = parseUpdateManifestUris(
        ' https://a.example/update.json , ,https://a.example/update.json,ftp://b.example/x,not a url, http://b.example/update.json ',
      );
      expect(uris.map((u) => u.toString()).toList(), <String>[
        'https://a.example/update.json',
        'http://b.example/update.json',
      ]);
      expect(parseUpdateManifestUris(''), isEmpty);
      expect(parseUpdateManifestUris('   ,  '), isEmpty);
    });
  });

  group('更新控制器', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('kesong-update-test-');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    ProviderContainer makeContainer({
      required _FakeNetwork network,
      required _FakeBridge bridge,
      Uri? manifestUri,
      List<Uri>? manifestUris,
      bool unconfigured = false,
      UpdatePlatform platform = UpdatePlatform.android,
      MemoryKeyValueStore? store,
      DateTime Function()? clock,
      Duration? autoCheckInterval,
      bool autoCheckEnabled = true,
    }) {
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(
            store ?? MemoryKeyValueStore(),
          ),
          updateNetworkProvider.overrideWithValue(network),
          updateBridgeProvider.overrideWithValue(bridge),
          updateManifestUrisProvider.overrideWithValue(
            unconfigured
                ? const <Uri>[]
                : (manifestUris ??
                      <Uri>[
                        manifestUri ??
                            Uri.parse('https://example.com/update.json'),
                      ]),
          ),
          updatePlatformProvider.overrideWithValue(platform),
          updateDownloadDirProvider.overrideWithValue(tempDir),
          updateAutoCheckEnabledProvider.overrideWithValue(autoCheckEnabled),
          if (clock != null) updateClockProvider.overrideWithValue(clock),
          if (autoCheckInterval != null)
            updateAutoCheckIntervalProvider.overrideWithValue(
              autoCheckInterval,
            ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('未配置更新地址时不发请求，提示还没配置', () async {
      final network = _FakeNetwork()..manifestText = _manifestText();
      final bridge = _FakeBridge();
      final container = makeContainer(
        network: network,
        bridge: bridge,
        unconfigured: true,
      );
      await container.read(updateControllerProvider.notifier).check();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.unconfigured);
      expect(state.error, contains('还没配置'));
      expect(network.fetchCalls, 0);
    });

    test('远端有新版时进入 available 并选择当前平台安装包', () async {
      final network = _FakeNetwork()..manifestText = _manifestText();
      final bridge = _FakeBridge();
      final container = makeContainer(
        network: network,
        bridge: bridge,
        platform: UpdatePlatform.ios,
      );
      await container.read(updateControllerProvider.notifier).check();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.manifest!.version, '2.1.0');
      expect(state.artifact!.url, contains('.ipa'));
      expect(state.current!.label, '1.0.0');
    });

    test('Android 根据已安装包 ABI 选择对应的分架构安装包', () async {
      final manifest = _manifestText(
        android: <String, Object?>{
          'arm64-v8a': <String, Object?>{
            'url': 'https://example.com/downloads/可颂-2.1.0-arm64.apk',
          },
          'armeabi-v7a': <String, Object?>{
            'url': 'https://example.com/downloads/可颂-2.1.0-v7a.apk',
          },
          'universal': <String, Object?>{
            'url': 'https://example.com/downloads/可颂-2.1.0-universal.apk',
          },
        },
      );
      final bridge = _FakeBridge()..abi = 'armeabi-v7a';
      final network = _FakeNetwork()..manifestText = manifest;
      final container = makeContainer(network: network, bridge: bridge);
      await container.read(updateControllerProvider.notifier).check();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.artifact!.url, contains('v7a'));
      expect(bridge.abiCalls, 1);

      final bridge64 = _FakeBridge()..abi = 'arm64-v8a';
      final container64 = makeContainer(
        network: _FakeNetwork()..manifestText = manifest,
        bridge: bridge64,
      );
      await container64.read(updateControllerProvider.notifier).check();
      expect(
        container64.read(updateControllerProvider).artifact!.url,
        contains('arm64'),
      );

      final bridgeX86 = _FakeBridge()..abi = 'x86_64';
      final containerX86 = makeContainer(
        network: _FakeNetwork()..manifestText = manifest,
        bridge: bridgeX86,
      );
      await containerX86.read(updateControllerProvider.notifier).check();
      expect(
        containerX86.read(updateControllerProvider).artifact!.url,
        contains('universal'),
      );
    });

    test('版本相同且构建号不高于当前时视为最新', () async {
      final network = _FakeNetwork()
        ..manifestText = _manifestText(version: '1.0.0', build: 2);
      final container = makeContainer(network: network, bridge: _FakeBridge());
      await container.read(updateControllerProvider.notifier).check();
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.upToDate,
      );
    });

    test('远端更新但缺少当前平台安装包时给出明确错误', () async {
      final network = _FakeNetwork()
        ..manifestText = _manifestText(includeAndroid: false);
      final container = makeContainer(
        network: network,
        bridge: _FakeBridge(),
        platform: UpdatePlatform.android,
      );
      await container.read(updateControllerProvider.notifier).check();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.error);
      expect(state.error, contains('Android 安装包'));
    });

    test('检查网络失败保留可读错误，重试成功后恢复', () async {
      final network = _FakeNetwork()
        ..manifestText = _manifestText()
        ..fetchError = const UpdateException('网络连接失败，请检查网络后重试');
      final container = makeContainer(network: network, bridge: _FakeBridge());
      await container.read(updateControllerProvider.notifier).check();
      expect(container.read(updateControllerProvider).phase, UpdatePhase.error);
      expect(container.read(updateControllerProvider).error, '网络连接失败，请检查网络后重试');
      network.fetchError = null;
      await container.read(updateControllerProvider.notifier).check();
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.available,
      );
    });

    test('主清单连不上时回退到备用清单，主清单正常时不请求备用', () async {
      final primary = Uri.parse('https://gitee.example/update.json');
      final fallback = Uri.parse('https://github.example/update.json');

      final fallbackNetwork = _FakeNetwork()
        ..fetchErrorsByUri[primary.toString()] = const UpdateException(
          '网络连接失败，请检查网络后重试',
        )
        ..manifestByUri[fallback.toString()] = _manifestText();
      final fallbackContainer = makeContainer(
        network: fallbackNetwork,
        bridge: _FakeBridge(),
        manifestUris: <Uri>[primary, fallback],
      );
      await fallbackContainer.read(updateControllerProvider.notifier).check();
      expect(
        fallbackContainer.read(updateControllerProvider).phase,
        UpdatePhase.available,
      );
      expect(fallbackNetwork.fetchUris, <Uri>[primary, fallback]);

      // 主清单拿到 HTML 之类无法解析的内容时同样回退。
      final brokenNetwork = _FakeNetwork()
        ..manifestByUri[primary.toString()] = '<html>502 Bad Gateway</html>'
        ..manifestByUri[fallback.toString()] = _manifestText();
      final brokenContainer = makeContainer(
        network: brokenNetwork,
        bridge: _FakeBridge(),
        manifestUris: <Uri>[primary, fallback],
      );
      await brokenContainer.read(updateControllerProvider.notifier).check();
      expect(
        brokenContainer.read(updateControllerProvider).phase,
        UpdatePhase.available,
      );
      expect(brokenNetwork.fetchUris, <Uri>[primary, fallback]);

      final primaryNetwork = _FakeNetwork()
        ..manifestByUri[primary.toString()] = _manifestText();
      final primaryContainer = makeContainer(
        network: primaryNetwork,
        bridge: _FakeBridge(),
        manifestUris: <Uri>[primary, fallback],
      );
      await primaryContainer.read(updateControllerProvider.notifier).check();
      expect(
        primaryContainer.read(updateControllerProvider).phase,
        UpdatePhase.available,
      );
      expect(primaryNetwork.fetchUris, <Uri>[primary]);
    });

    test('主备清单都失败时报错，之后重试成功', () async {
      final primary = Uri.parse('https://gitee.example/update.json');
      final fallback = Uri.parse('https://github.example/update.json');
      final network = _FakeNetwork()
        ..fetchErrorsByUri[primary.toString()] = const UpdateException(
          '检查更新超时，请检查网络后重试',
        )
        ..fetchErrorsByUri[fallback.toString()] = const UpdateException(
          '网络连接失败，请检查网络后重试',
        );
      final container = makeContainer(
        network: network,
        bridge: _FakeBridge(),
        manifestUris: <Uri>[primary, fallback],
      );
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      var state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.error);
      expect(state.error, '网络连接失败，请检查网络后重试');
      expect(network.fetchUris, <Uri>[primary, fallback]);

      network.fetchErrorsByUri.remove(fallback.toString());
      network.manifestByUri[fallback.toString()] = _manifestText();
      await notifier.check();
      state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
    });

    test('Android 下载并校验通过后调起系统安装，文件保留且路径为 apk', () async {
      final bytes = Uint8List.fromList(
        List<int>.generate(2048, (i) => i % 251),
      );
      final sha = sha256.convert(bytes).toString();
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/downloads/可颂-2.1.0.apk',
            'sha256': sha,
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(bytes);
              onProgress(bytes.length, bytes.length);
            };
      final bridge = _FakeBridge();
      final container = makeContainer(network: network, bridge: bridge);
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.downloaded);
      expect(state.error, isNull);
      expect(state.installError, isNull);
      expect(state.fileName, endsWith('.apk'));
      expect(state.filePath, isNotNull);
      expect(File(state.filePath!).existsSync(), isTrue);
      expect(File(state.filePath!).lengthSync(), bytes.length);
      expect(bridge.installedPath, state.filePath);
      expect(bridge.calls, hasLength(1));
    });

    test('iOS 下载后走系统分享交给签名安装工具，不调用 Android 安装', () async {
      final bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          ios: <String, Object?>{
            'url': 'https://example.com/downloads/可颂-2.1.0.ipa',
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(bytes);
              onProgress(bytes.length, bytes.length);
            };
      final bridge = _FakeBridge();
      final container = makeContainer(
        network: network,
        bridge: bridge,
        platform: UpdatePlatform.ios,
      );
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.downloaded);
      expect(bridge.sharedPath, state.filePath);
      expect(bridge.sharedName, endsWith('.ipa'));
      expect(bridge.installedPath, isNull);
      expect(bridge.calls.single, startsWith('share:'));
    });

    test('SHA-256 不匹配时删除安装包并回到可重试状态', () async {
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/app.apk',
            'sha256': '0' * 64,
          },
        );
      final bridge = _FakeBridge();
      final container = makeContainer(network: network, bridge: bridge);
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.error, contains('校验失败'));
      expect(state.filePath, isNull);
      expect(bridge.calls, isEmpty);
      expect(tempDir.listSync(), isEmpty);
    });

    test('大小不一致时拒绝安装并删除残缺文件', () async {
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/app.apk',
            'size': 999,
          },
        );
      final bridge = _FakeBridge();
      final container = makeContainer(network: network, bridge: bridge);
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.error, contains('大小不对'));
      expect(bridge.calls, isEmpty);
      expect(tempDir.listSync(), isEmpty);
    });

    test('下载中取消会中止请求、删除临时文件并回到可更新状态', () async {
      final started = Completer<void>();
      final network = _FakeNetwork()
        ..manifestText = _manifestText()
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(<int>[1, 2, 3]);
              onProgress(10, 100);
              started.complete();
              while (!isCancelled()) {
                await Future<void>.delayed(const Duration(milliseconds: 5));
              }
              throw const UpdateCancelled();
            };
      final container = makeContainer(network: network, bridge: _FakeBridge());
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      final future = notifier.startUpdate();
      await started.future;
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.downloading,
      );
      notifier.cancelDownload();
      await future;
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.error, isNull);
      expect(state.filePath, isNull);
      expect(tempDir.listSync(), isEmpty);
    });

    test('Android 缺安装权限时提示并允许去设置后重试', () async {
      final bytes = Uint8List.fromList(<int>[9, 8, 7]);
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/app.apk',
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(bytes);
              onProgress(bytes.length, bytes.length);
            };
      final bridge = _FakeBridge()
        ..installError = const UpdatePermissionException(
          '请先允许「可颂」安装应用，再回来重试安装',
        );
      final container = makeContainer(network: network, bridge: bridge);
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      var state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.downloaded);
      expect(state.needsInstallPermission, isTrue);
      expect(state.installError, contains('允许'));
      await notifier.openInstallPermissionSettings();
      expect(bridge.permissionSettingsCalls, 1);
      bridge.installError = null;
      await notifier.startUpdate();
      state = container.read(updateControllerProvider);
      expect(state.needsInstallPermission, isFalse);
      expect(state.installError, isNull);
      expect(bridge.installedPath, state.filePath);
    });

    test('下载失败后可重新下载，不会残留坏文件', () async {
      final bytes = Uint8List.fromList(<int>[1, 2, 3]);
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/app.apk',
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(<int>[1]);
              throw const UpdateException('下载超时，请检查网络后重试');
            };
      final container = makeContainer(network: network, bridge: _FakeBridge());
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.available,
      );
      expect(container.read(updateControllerProvider).error, contains('下载超时'));
      expect(tempDir.listSync(), isEmpty);

      network.downloadHandler =
          (uri, target, onProgress, isCancelled, expectedTotal) async {
            await target.parent.create(recursive: true);
            await target.writeAsBytes(bytes);
            onProgress(bytes.length, bytes.length);
          };
      await notifier.startUpdate();
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.downloaded,
      );
      expect(tempDir.listSync(), hasLength(1));
    });

    test('主地址下载失败时自动改用镜像并完成安装', () async {
      final bytes = Uint8List.fromList(List<int>.generate(512, (i) => i % 7));
      final sha = sha256.convert(bytes).toString();
      final primary = 'https://gitee.example/kesong-2.1.0.apk';
      final mirror = 'https://github.example/kesong-2.1.0.apk';
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': primary,
            'mirrors': <String>[mirror],
            'sha256': sha,
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              if (uri.toString() == primary) {
                await target.parent.create(recursive: true);
                await target.writeAsBytes(<int>[1, 2, 3]);
                throw const UpdateException('下载失败（HTTP 502）');
              }
              await target.parent.create(recursive: true);
              await target.writeAsBytes(bytes);
              onProgress(bytes.length, bytes.length);
            };
      final bridge = _FakeBridge();
      final container = makeContainer(network: network, bridge: bridge);
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.downloaded);
      expect(state.error, isNull);
      expect(network.downloadUris.map((u) => u.toString()).toList(), <String>[
        primary,
        mirror,
      ]);
      expect(File(state.filePath!).lengthSync(), bytes.length);
      expect(bridge.installedPath, state.filePath);
    });

    test('镜像包校验不通过时不会安装，回到可更新态并清理临时文件', () async {
      final primary = 'https://gitee.example/kesong-2.1.0.apk';
      final mirror = 'https://github.example/kesong-2.1.0.apk';
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': primary,
            'mirrors': <String>[mirror],
            'sha256': '0' * 64,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              if (uri.toString() == primary) {
                throw const UpdateException('下载失败（HTTP 502）');
              }
              await target.parent.create(recursive: true);
              await target.writeAsBytes(<int>[1, 2, 3]);
              onProgress(3, 3);
            };
      final bridge = _FakeBridge();
      final container = makeContainer(network: network, bridge: bridge);
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.error, contains('校验失败'));
      expect(state.filePath, isNull);
      expect(bridge.calls, isEmpty);
      expect(tempDir.listSync(), isEmpty);
    });

    test('主地址与镜像都失败时回到可更新态并清理临时文件', () async {
      final primary = 'https://gitee.example/kesong-2.1.0.apk';
      final mirror = 'https://github.example/kesong-2.1.0.apk';
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': primary,
            'mirrors': <String>[mirror],
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(<int>[1]);
              if (uri.toString() == primary) {
                throw const UpdateException('下载超时，请检查网络后重试');
              }
              throw const UpdateException('下载失败（HTTP 503）');
            };
      final container = makeContainer(network: network, bridge: _FakeBridge());
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.error, contains('下载失败'));
      expect(network.downloadUris, hasLength(2));
      expect(tempDir.listSync(), isEmpty);
    });

    test('下载中取消后不会继续尝试镜像', () async {
      final started = Completer<void>();
      final primary = 'https://gitee.example/kesong-2.1.0.apk';
      final mirror = 'https://github.example/kesong-2.1.0.apk';
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': primary,
            'mirrors': <String>[mirror],
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(<int>[1, 2, 3]);
              onProgress(10, 100);
              started.complete();
              while (!isCancelled()) {
                await Future<void>.delayed(const Duration(milliseconds: 5));
              }
              throw const UpdateCancelled();
            };
      final container = makeContainer(network: network, bridge: _FakeBridge());
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      final future = notifier.startUpdate();
      await started.future;
      notifier.cancelDownload();
      await future;
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.error, isNull);
      expect(network.downloadUris, hasLength(1));
      expect(tempDir.listSync(), isEmpty);
    });

    test('下载完成后安装包被清理时再次安装会提示重新下载', () async {
      final bytes = Uint8List.fromList(<int>[1, 2, 3]);
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/app.apk',
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(bytes);
              onProgress(bytes.length, bytes.length);
            };
      final container = makeContainer(network: network, bridge: _FakeBridge());
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.check();
      await notifier.startUpdate();
      final path = container.read(updateControllerProvider).filePath!;
      await File(path).delete();
      await notifier.startUpdate();
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.error, contains('失效'));
    });
  });

  group('自动检查更新与忽略版本', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('kesong-update-auto-');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    ProviderContainer makeContainer({
      required _FakeNetwork network,
      _FakeBridge? bridge,
      MemoryKeyValueStore? store,
      DateTime Function()? clock,
      Duration interval = const Duration(hours: 12),
      UpdatePlatform platform = UpdatePlatform.android,
    }) {
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(
            store ?? MemoryKeyValueStore(),
          ),
          updateNetworkProvider.overrideWithValue(network),
          updateBridgeProvider.overrideWithValue(bridge ?? _FakeBridge()),
          updateManifestUrisProvider.overrideWithValue(<Uri>[
            Uri.parse('https://example.com/update.json'),
          ]),
          updatePlatformProvider.overrideWithValue(platform),
          updateDownloadDirProvider.overrideWithValue(tempDir),
          updateAutoCheckEnabledProvider.overrideWithValue(true),
          updateAutoCheckIntervalProvider.overrideWithValue(interval),
          if (clock != null) updateClockProvider.overrideWithValue(clock),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('元信息编解码宽松容错，版本标识区分构建号与忽略态', () {
      expect(updateVersionKey(version: '1.0.2', build: 4), '1.0.2+4');
      expect(
        updateVersionKey(version: '1.0.2', build: 4),
        isNot(updateVersionKey(version: '1.0.2', build: 5)),
      );
      final checkedAt = DateTime.fromMillisecondsSinceEpoch(1790000000000);
      final meta = UpdateMeta(
        lastCheckedAt: checkedAt,
        notifiedVersion: '1.0.2+5',
        dismissedVersion: '1.0.2+4',
      );
      final decoded = UpdateMeta.decode(meta.encode());
      expect(decoded.lastCheckedAt, checkedAt);
      expect(decoded.notifiedVersion, '1.0.2+5');
      expect(decoded.dismissedVersion, '1.0.2+4');
      expect(decoded.hasPendingNotice, isTrue);
      expect(UpdateMeta.decode('not json').lastCheckedAt, isNull);
      expect(
        UpdateMeta.decode(
          '{"lastCheckedAtMs":"oops","notifiedVersion":123,"dismissedVersion":"  "}',
        ).notifiedVersion,
        isNull,
      );
      expect(UpdateMeta.decode('[]').dismissedVersion, isNull);

      const manifest = UpdateManifest(
        version: '1.0.2',
        build: 5,
        notes: '',
        android: UpdateArtifact(url: 'https://example.com/app.apk'),
      );
      const visible = UpdateState(
        phase: UpdatePhase.available,
        manifest: manifest,
        artifact: UpdateArtifact(url: 'https://example.com/app.apk'),
        dismissedVersionKey: '1.0.2+4',
      );
      expect(visible.noticeVersion, '1.0.2');
      expect(visible.hasUpdateNotice, isTrue);
      const hidden = UpdateState(
        phase: UpdatePhase.available,
        manifest: manifest,
        artifact: UpdateArtifact(url: 'https://example.com/app.apk'),
        dismissedVersionKey: '1.0.2+5',
      );
      expect(hidden.noticeVersion, isNull);
      expect(hidden.hasUpdateNotice, isFalse);
    });

    test('首次自动检查发现新版进入 available 并写入通知元信息', () async {
      final store = MemoryKeyValueStore();
      var now = DateTime(2026, 12, 19, 10);
      final network = _FakeNetwork()..manifestText = _manifestText();
      final container = makeContainer(
        network: network,
        store: store,
        clock: () => now,
      );
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.autoCheckIfDue(coldStart: true);
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.error, isNull);
      expect(state.noticeVersion, '2.1.0');
      expect(network.fetchCalls, 1);

      final meta = UpdateMeta.decode(store.values[kUpdateMetaKey]);
      expect(meta.lastCheckedAt, now);
      expect(meta.notifiedVersion, '2.1.0+2');
      expect(meta.dismissedVersion, isNull);
    });

    test('自动检查按间隔节流：12 小时内回前台不重复请求，满间隔后补查', () async {
      final store = MemoryKeyValueStore();
      var now = DateTime(2026, 12, 19, 10);
      final network = _FakeNetwork()
        ..manifestText = _manifestText(version: '1.0.0', build: 2);
      final container = makeContainer(
        network: network,
        store: store,
        clock: () => now,
      );
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.autoCheckIfDue(coldStart: true);
      expect(network.fetchCalls, 1);
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.upToDate,
      );

      now = now.add(const Duration(hours: 11, minutes: 59));
      await notifier.autoCheckIfDue();
      expect(network.fetchCalls, 1);

      now = now.add(const Duration(minutes: 1));
      await notifier.autoCheckIfDue();
      expect(network.fetchCalls, 2);
    });

    test('重启后仍有未处理的新版提醒时冷启动补查一次，普通回前台仍遵守节流', () async {
      final now = DateTime(2026, 12, 19, 10);
      final store = MemoryKeyValueStore()
        ..values[kUpdateMetaKey] = UpdateMeta(
          lastCheckedAt: now.subtract(const Duration(minutes: 20)),
          notifiedVersion: '2.1.0+2',
        ).encode();
      final network = _FakeNetwork()..manifestText = _manifestText();
      final container = makeContainer(
        network: network,
        store: store,
        clock: () => now,
      );
      final notifier = container.read(updateControllerProvider.notifier);

      await notifier.autoCheckIfDue();
      expect(network.fetchCalls, 0);

      await notifier.autoCheckIfDue(coldStart: true);
      expect(network.fetchCalls, 1);
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.noticeVersion, '2.1.0');
    });

    test('自动检查失败完全静默并记录尝试时间，手动检查仍展示错误', () async {
      var now = DateTime(2026, 12, 19, 10);
      final store = MemoryKeyValueStore();
      final network = _FakeNetwork()
        ..fetchError = const UpdateException('网络连接失败，请检查网络后重试');
      final container = makeContainer(
        network: network,
        store: store,
        clock: () => now,
      );
      final notifier = container.read(updateControllerProvider.notifier);

      await notifier.autoCheckIfDue(coldStart: true);
      var state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.idle);
      expect(state.error, isNull);
      expect(network.fetchCalls, 1);
      final meta = UpdateMeta.decode(store.values[kUpdateMetaKey]);
      expect(meta.lastCheckedAt, now);
      expect(meta.notifiedVersion, isNull);

      await notifier.autoCheckIfDue(coldStart: true);
      expect(network.fetchCalls, 1);

      now = now.add(const Duration(hours: 13));
      await notifier.check();
      state = container.read(updateControllerProvider);
      expect(network.fetchCalls, 2);
      expect(state.phase, UpdatePhase.error);
      expect(state.error, '网络连接失败，请检查网络后重试');
    });

    test('自动检查发现新版但缺当前平台安装包时保持静默，不写错误态', () async {
      final store = MemoryKeyValueStore();
      final network = _FakeNetwork()
        ..manifestText = _manifestText(includeAndroid: false);
      final container = makeContainer(
        network: network,
        store: store,
        clock: () => DateTime(2026, 12, 19, 10),
        platform: UpdatePlatform.android,
      );
      await container
          .read(updateControllerProvider.notifier)
          .autoCheckIfDue(coldStart: true);
      final state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.idle);
      expect(state.error, isNull);
      expect(state.noticeVersion, isNull);
      final meta = UpdateMeta.decode(store.values[kUpdateMetaKey]);
      expect(meta.lastCheckedAt, isNotNull);
      expect(meta.notifiedVersion, isNull);
    });

    test('忽略当前版本后不再提示；同版本冷启动不补查，更高版本会重新提示', () async {
      var now = DateTime(2026, 12, 19, 10);
      final store = MemoryKeyValueStore();
      final network = _FakeNetwork()..manifestText = _manifestText();
      final bridge = _FakeBridge();
      final container = makeContainer(
        network: network,
        bridge: bridge,
        store: store,
        clock: () => now,
      );
      final notifier = container.read(updateControllerProvider.notifier);
      await notifier.autoCheckIfDue(coldStart: true);
      expect(container.read(updateControllerProvider).noticeVersion, '2.1.0');

      await notifier.dismissNotice();
      var state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.noticeVersion, isNull);
      expect(state.hasUpdateNotice, isFalse);
      var meta = UpdateMeta.decode(store.values[kUpdateMetaKey]);
      expect(meta.dismissedVersion, '2.1.0+2');

      // 同一版本手动重查仍然拿到 available，但轻提示继续隐藏。
      await notifier.check();
      state = container.read(updateControllerProvider);
      expect(state.phase, UpdatePhase.available);
      expect(state.noticeVersion, isNull);

      // 重开 App 且仍在节流间隔内：已忽略的版本不会触发冷启动补查。
      final restarted = makeContainer(
        network: network,
        bridge: bridge,
        store: store,
        clock: () => now,
      );
      await restarted
          .read(updateControllerProvider.notifier)
          .autoCheckIfDue(coldStart: true);
      expect(network.fetchCalls, 2); // 仅前面首次自动检查 + 手动重查
      expect(restarted.read(updateControllerProvider).phase, UpdatePhase.idle);

      // 过了间隔且发布更高版本：重新出现提醒。
      now = now.add(const Duration(hours: 12));
      network.manifestText = _manifestText(version: '2.2.0', build: 3);
      final reopened = makeContainer(
        network: network,
        bridge: bridge,
        store: store,
        clock: () => now,
      );
      await reopened
          .read(updateControllerProvider.notifier)
          .autoCheckIfDue(coldStart: true);
      state = reopened.read(updateControllerProvider);
      expect(state.noticeVersion, '2.2.0');
      meta = UpdateMeta.decode(store.values[kUpdateMetaKey]);
      expect(meta.notifiedVersion, '2.2.0+3');
      expect(meta.dismissedVersion, '2.1.0+2');
    });

    test('自动检查不覆盖手动检查中、下载中与已下载状态', () async {
      final gate = Completer<void>();
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/app.apk',
            'size': 2,
          },
        );
      final container = makeContainer(network: network);
      final notifier = container.read(updateControllerProvider.notifier);

      // 手动检查进行中的门控占住请求，自动检查直接让路。
      network.fetchGate = Completer<void>();
      final manual = notifier.check();
      while (network.fetchCalls < 1) {
        await Future<void>.delayed(Duration.zero);
      }
      await notifier.autoCheckIfDue(coldStart: true);
      expect(network.fetchCalls, 1);
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.checking,
      );
      network.fetchGate!.complete();
      network.fetchGate = null;
      await manual;
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.available,
      );

      // 下载中自动检查不请求、不覆盖 downloading。
      network.downloadHandler =
          (uri, target, onProgress, isCancelled, expectedTotal) async {
            await target.parent.create(recursive: true);
            onProgress(1, 2);
            await gate.future;
            await target.writeAsBytes(<int>[1, 2]);
            onProgress(2, 2);
          };
      final updating = notifier.startUpdate();
      while (container.read(updateControllerProvider).phase !=
          UpdatePhase.downloading) {
        await Future<void>.delayed(Duration.zero);
      }
      await notifier.autoCheckIfDue(coldStart: true);
      expect(network.fetchCalls, 1);
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.downloading,
      );

      // 下载完成并进入已下载状态后，自动检查仍不覆盖。
      gate.complete();
      await updating;
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.downloaded,
      );
      await notifier.autoCheckIfDue(coldStart: true);
      expect(network.fetchCalls, 1);
      expect(
        container.read(updateControllerProvider).phase,
        UpdatePhase.downloaded,
      );
    });
  });

  group('更新面板与设置入口', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('kesong-update-ui-');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<void> pumpSettings(
      WidgetTester tester, {
      required _FakeNetwork network,
      required _FakeBridge bridge,
      Uri? manifestUri,
      List<Uri>? manifestUris,
      bool unconfigured = false,
      UpdatePlatform platform = UpdatePlatform.android,
    }) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
            updateNetworkProvider.overrideWithValue(network),
            updateBridgeProvider.overrideWithValue(bridge),
            updateManifestUrisProvider.overrideWithValue(
              unconfigured
                  ? const <Uri>[]
                  : (manifestUris ??
                        <Uri>[
                          manifestUri ??
                              Uri.parse('https://example.com/update.json'),
                        ]),
            ),
            updatePlatformProvider.overrideWithValue(platform),
            updateDownloadDirProvider.overrideWithValue(tempDir),
          ],
          child: MaterialApp(
            theme: kesongThemeFor(KesongThemeStyle.cream, Brightness.light),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
    }

    Future<void> openUpdateSheet(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.text('检查更新'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
    }

    // widget 测试运行在 FakeAsync 里，文件读写每一步都要放回真实事件循环再 pump。
    Future<void> pumpUntilFound(
      WidgetTester tester,
      Finder finder, {
      bool settle = true,
    }) async {
      var found = false;
      // 全量测试并行跑时磁盘哈希/临时文件写入可能超过 1 秒，留足等待余量。
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
        if (finder.evaluate().isNotEmpty) {
          found = true;
          break;
        }
      }
      if (settle && found) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('设置页关于区显示版本与检查更新入口，未配置时给出说明', (tester) async {
      final network = _FakeNetwork()..manifestText = _manifestText();
      await pumpSettings(
        tester,
        network: network,
        bridge: _FakeBridge(),
        unconfigured: true,
      );
      await tester.scrollUntilVisible(
        find.text('检查更新'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      // 「播放」分组多了本地音乐开关后关于区整体下移，先往回滚一段让版本标题进入缓存再断言。
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 260));
      await tester.pump();
      expect(find.text('版本'), findsNothing);
      expect(find.text('v1.0.0'), findsOneWidget);
      expect(find.textContaining('(2)'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('检查更新'),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.text('检查更新'), findsOneWidget);

      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-sheet')), findsOneWidget);
      expect(find.text('当前版本 v1.0.0'), findsOneWidget);
      expect(find.text('更新服务还没配置'), findsOneWidget);
      expect(network.fetchCalls, 0);

      await tester.tap(find.byKey(const Key('update-primary')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-sheet')), findsNothing);
    });

    testWidgets('有新版本时只展示最新说明，旧版本收进更新历史', (tester) async {
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          notes: '最新版：新增应用内更新。',
          history: <Map<String, Object?>>[
            <String, Object?>{'version': '0.9.0', 'notes': '旧版：双主题上线。'},
          ],
        );
      await pumpSettings(
        tester,
        network: network,
        bridge: _FakeBridge(),
        platform: UpdatePlatform.ios,
      );
      await openUpdateSheet(tester);

      expect(find.text('发现新版本'), findsOneWidget);
      expect(find.text('v2.1.0'), findsOneWidget);
      expect(find.text('最新版：新增应用内更新。'), findsOneWidget);
      expect(find.textContaining('旧版：双主题上线'), findsNothing);
      expect(find.textContaining('签名安装工具'), findsWidgets);
      expect(find.textContaining('TrollStore'), findsNothing);

      await tester.tap(find.text('查看更新历史'));
      await tester.pumpAndSettle();
      expect(find.text('更新历史'), findsOneWidget);
      expect(find.textContaining('旧版：双主题上线'), findsOneWidget);

      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      expect(find.text('更新历史'), findsNothing);
      expect(find.text('发现新版本'), findsOneWidget);
    });

    testWidgets('iOS 下载完成后展示分享安装包并调用分享通道', (tester) async {
      final bytes = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          ios: <String, Object?>{
            'url': 'https://example.com/可颂-2.1.0.ipa',
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(bytes);
              onProgress(bytes.length, bytes.length);
            };
      final bridge = _FakeBridge();
      await pumpSettings(
        tester,
        network: network,
        bridge: bridge,
        platform: UpdatePlatform.ios,
      );
      await openUpdateSheet(tester);
      await tester.tap(find.byKey(const Key('update-primary')));
      await pumpUntilFound(tester, find.text('安装包已准备好'));

      expect(find.text('安装包已准备好'), findsOneWidget);
      expect(find.text('分享安装包'), findsOneWidget);
      expect(find.textContaining('TrollStore'), findsNothing);
      expect(bridge.sharedPath, isNotNull);
      expect(bridge.sharedPath, endsWith('.ipa'));
      expect(bridge.installedPath, isNull);
    });

    testWidgets('Android 缺安装权限时显示引导，授权后重试安装成功', (tester) async {
      final bytes = Uint8List.fromList(<int>[3, 2, 1]);
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/可颂-2.1.0.apk',
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              await target.writeAsBytes(bytes);
              onProgress(bytes.length, bytes.length);
            };
      final bridge = _FakeBridge()
        ..installError = const UpdatePermissionException(
          '请先允许「可颂」安装应用，再回来重试安装',
        );
      await pumpSettings(tester, network: network, bridge: bridge);
      await openUpdateSheet(tester);
      await tester.tap(find.byKey(const Key('update-primary')));
      await pumpUntilFound(tester, find.text('安装包已准备好'));

      expect(find.text('安装包已准备好'), findsOneWidget);
      expect(find.textContaining('允许「可颂」安装应用'), findsOneWidget);
      expect(find.text('去开启安装权限'), findsOneWidget);
      expect(find.text('重试安装'), findsOneWidget);

      await tester.tap(find.byKey(const Key('update-permission')));
      await tester.pumpAndSettle();
      expect(bridge.permissionSettingsCalls, 1);

      bridge.installError = null;
      await tester.tap(find.byKey(const Key('update-primary')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();
      expect(bridge.installedPath, isNotNull);
      expect(find.text('重试安装'), findsNothing);
      expect(find.text('打开系统安装器'), findsOneWidget);
    });

    testWidgets('下载中显示百分比和取消按钮，完成后自动进入准备安装状态', (tester) async {
      final bytes = Uint8List.fromList(List<int>.filled(100, 7));
      final gate = Completer<void>();
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/可颂-2.1.0.apk',
            'size': bytes.length,
          },
        )
        ..downloadHandler =
            (uri, target, onProgress, isCancelled, expectedTotal) async {
              await target.parent.create(recursive: true);
              onProgress(50, bytes.length);
              await gate.future;
              await target.writeAsBytes(bytes);
              onProgress(bytes.length, bytes.length);
            };
      final bridge = _FakeBridge();
      await pumpSettings(tester, network: network, bridge: bridge);
      await openUpdateSheet(tester);
      await tester.tap(find.byKey(const Key('update-primary')));
      await pumpUntilFound(tester, find.text('50%'), settle: false);

      expect(find.byKey(const Key('update-progress')), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.byKey(const Key('update-cancel')), findsOneWidget);

      gate.complete();
      await pumpUntilFound(tester, find.text('安装包已准备好'));
      expect(find.text('安装包已准备好'), findsOneWidget);
      expect(find.text('打开系统安装器'), findsOneWidget);
      expect(bridge.installedPath, isNotNull);
    });

    testWidgets('校验失败时在面板里提示并可重新下载', (tester) async {
      final network = _FakeNetwork()
        ..manifestText = _manifestText(
          android: <String, Object?>{
            'url': 'https://example.com/app.apk',
            'sha256': '0' * 64,
          },
        );
      final bridge = _FakeBridge();
      await pumpSettings(tester, network: network, bridge: bridge);
      await openUpdateSheet(tester);
      await tester.tap(find.byKey(const Key('update-primary')));
      await pumpUntilFound(tester, find.textContaining('校验失败'));

      expect(find.textContaining('校验失败'), findsOneWidget);
      expect(find.text('重新下载'), findsOneWidget);
      expect(bridge.calls, isEmpty);
    });

    testWidgets('检查失败时可重试，重试成功后显示已是最新', (tester) async {
      final network = _FakeNetwork()
        ..manifestText = _manifestText(version: '1.0.0', build: 2)
        ..fetchError = const UpdateException('网络连接失败，请检查网络后重试');
      await pumpSettings(tester, network: network, bridge: _FakeBridge());
      await openUpdateSheet(tester);

      expect(find.text('检查更新没成功'), findsOneWidget);
      expect(find.text('网络连接失败，请检查网络后重试'), findsOneWidget);

      network.fetchError = null;
      await tester.tap(find.byKey(const Key('update-primary')));
      await tester.pumpAndSettle();
      expect(find.text('已经是最新版本'), findsOneWidget);
      expect(find.textContaining('就是最新版'), findsOneWidget);
    });
  });

  group('原生桥接', () {
    const channel = MethodChannel('com.yd.kesong.music/share');

    void mockChannel(Future<Object?> Function(MethodCall call) handler) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, handler);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
    }

    test('读取原生包版本与分享安装包参数', () async {
      final calls = <MethodCall>[];
      mockChannel((call) async {
        calls.add(call);
        if (call.method == 'getAppVersion') {
          return <String, Object?>{'version': '2.3.4', 'build': 12};
        }
        return true;
      });
      final bridge = MethodChannelUpdateBridge();
      final version = await bridge.currentVersion();
      expect(version.version, '2.3.4');
      expect(version.build, 12);
      await bridge.shareFile('/tmp/app.ipa', name: '可颂-2.3.4.ipa');
      final shareCall = calls.last;
      expect(shareCall.method, 'shareFile');
      expect(shareCall.arguments, <String, Object?>{
        'path': '/tmp/app.ipa',
        'name': '可颂-2.3.4.ipa',
      });
    });

    test('Android 缺安装权限会转换成专用异常，其他错误转换成可读消息', () async {
      mockChannel((call) async {
        if (call.method == 'installApk') {
          throw PlatformException(
            code: 'NEED_INSTALL_PERMISSION',
            message: '请先允许安装应用',
          );
        }
        if (call.method == 'openInstallPermissionSettings') {
          throw PlatformException(code: 'NO_SETTINGS', message: '打不开设置');
        }
        return null;
      });
      final bridge = MethodChannelUpdateBridge();
      await expectLater(
        bridge.installApk('/tmp/app.apk'),
        throwsA(
          isA<UpdatePermissionException>().having(
            (e) => e.message,
            'message',
            '请先允许安装应用',
          ),
        ),
      );
      await expectLater(
        bridge.openInstallPermissionSettings(),
        throwsA(
          isA<UpdateException>().having((e) => e.message, 'message', '打不开设置'),
        ),
      );
    });

    test('原生通道缺失时读取版本回退内置常量', () async {
      final bridge = MethodChannelUpdateBridge(
        channel: const MethodChannel('com.yd.kesong.music/missing_for_test'),
      );
      final version = await bridge.currentVersion();
      expect(version.version, kAppVersion);
      expect(version.build, kAppBuild);
    });
  });
}
