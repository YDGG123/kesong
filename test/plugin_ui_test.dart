import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:flutter/services.dart' show MethodChannel, SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/core/artifacts/artifact_downloader.dart';
import 'package:kesong/core/contact_links.dart';
import 'package:kesong/core/project_links.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/core/widgets/kesong_buttons.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/manager/plugin_channel_config.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart';
import 'package:kesong/features/plugins/manager/plugin_update.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/manager/plugin_storage_fs.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';
import 'package:kesong/features/plugins/ui/plugin_detail_page.dart';
import 'package:kesong/features/plugins/ui/plugins_page.dart';
import 'package:kesong/features/settings/open_source_page.dart';
import 'package:kesong/features/settings/settings_page.dart';
import 'package:material_ui/material_ui.dart';

import 'package:kesong/features/plugins/ui/plugin_widgets.dart';

import 'image_test_helpers.dart';
import 'support/plugin_test_support.dart' hide MemoryKeyValueStore;

const String _pluginId = 'hello-music';

PluginActivation _helloActivation({
  List<String> qualities = const <String>['standard'],
}) {
  return PluginActivation(
    sources: <RegisteredSource>[
      RegisteredSource(
        id: _pluginId,
        capabilities: <String, RegisteredCapability>{
          'search@1': const RegisteredCapability(
            methods: <String>{'searchSongs'},
            constants: <String, Object?>{},
          ),
          'playback.audio@1': RegisteredCapability(
            methods: const <String>{'getAudioSource'},
            constants: <String, Object?>{'qualities': qualities},
          ),
          'lyrics@1': const RegisteredCapability(
            methods: <String>{'getLyrics'},
            constants: <String, Object?>{},
          ),
        },
      ),
    ],
  );
}

Map<String, dynamic> _accountManifestMap() {
  return <String, dynamic>{
    ...sampleManifestMap(
      id: 'account-demo',
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'account-demo',
          'name': '酷狗音乐',
          'shortName': '酷狗',
          'color': '#E5896F',
          'requires': <String>['auth@1'],
          'enableNotice': '测试账号插件。',
        },
      ],
    ),
    'name': '酷狗账号',
    'description': '示例账号插件，只提供账号来源。',
  };
}

Map<String, dynamic> _pluginManifestMap({
  required String id,
  required String name,
  required String sourceId,
  required List<String> requires,
}) {
  return <String, dynamic>{
    ...sampleManifestMap(
      id: id,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': sourceId,
          'name': name,
          'shortName': sourceId.endsWith('haitang')
              ? '海棠'
              : sourceId.endsWith('qqbackup')
              ? 'QQ备源'
              : sourceId.split('-').last,
          'requires': requires,
        },
      ],
    ),
    'name': name,
  };
}

Map<String, dynamic> _effectsManifestMap({
  String id = 'autoeq-demo',
  String name = 'AutoEq 扩展数据',
  String version = '1.0.0',
}) {
  return <String, dynamic>{
    'plugin': 1,
    'id': id,
    'name': name,
    'version': version,
    'host': '>=1.0.3 <2.0.0',
    'author': 'Kesong',
    'description': '只读音效数据示例：提供耳机校正与预设包。',
    'capabilities': <String>['playback.effects@1'],
    'effects': <String, dynamic>{'data': 'effects.json'},
  };
}

Map<String, Object?> _effectsCurve({num bass = 0}) => <String, Object?>{
  'preampDb': 0,
  'autoPreamp': true,
  'bands': List<Object?>.filled(10, 0),
  'bassDb': bass,
  'trebleDb': 0,
  'stereoWidth': 1,
  'limiter': true,
};

Map<String, Object?> _effectsPayload() => <String, Object?>{
  'format': 'kesong.audioEffects.data',
  'version': 1,
  'presets': <Object?>[
    <String, Object?>{
      'pack': '音乐工作室包',
      'items': <Object?>[
        <String, Object?>{'name': '深夜人声', 'curve': _effectsCurve()},
        <String, Object?>{'name': '录音棚', 'curve': _effectsCurve(bass: -1)},
      ],
    },
    <String, Object?>{
      'pack': '驾驶与通勤包',
      'items': <Object?>[
        <String, Object?>{'name': '车载清晰', 'curve': _effectsCurve(bass: 1.5)},
      ],
    },
  ],
  'headphoneCorrections': <Object?>[
    <String, Object?>{
      'id': 'hifiman-edition-xs',
      'name': 'HiFiMAN Edition XS',
      'brand': 'HiFiMAN',
      'type': 'over-ear',
      'preampDb': -6.7,
      'filters': <Object?>[
        <String, Object?>{'type': 'LSC', 'fcHz': 105, 'gainDb': 4, 'q': 0.71},
        <String, Object?>{'type': 'PK', 'fcHz': 1800, 'gainDb': -2, 'q': 1.4},
      ],
    },
  ],
};

Map<String, String> _effectsPluginFiles({
  Map<String, dynamic>? manifest,
  String? rawData,
}) {
  return <String, String>{
    'plugin.json': jsonEncode(manifest ?? _effectsManifestMap()),
    'effects.json': rawData ?? jsonEncode(_effectsPayload()),
  };
}

PluginActivation _accountActivation() {
  return const PluginActivation(
    sources: <RegisteredSource>[
      RegisteredSource(
        id: 'account-demo',
        capabilities: <String, RegisteredCapability>{
          'auth@1': RegisteredCapability(
            methods: <String>{'login'},
            constants: <String, Object?>{},
          ),
        },
      ),
    ],
  );
}

class _FakeHost extends KesongPluginHost {
  _FakeHost() : super(channel: const MethodChannel('kesong.test/noop'));

  PickedPluginFile? nextFile;
  bool openUrlResult = true;
  final List<String> openedUrls = <String>[];

  @override
  Future<PickedPluginFile?> pickPluginFile() async => nextFile;

  @override
  Future<bool> openUrl(String url) async {
    openedUrls.add(url);
    return openUrlResult;
  }
}

class _FakeDownloader extends ArtifactDownloader {
  _FakeDownloader(this.onFetch);

  final Future<String> Function(Uri uri) onFetch;
  int fetchCalls = 0;

  @override
  Future<String> fetchText(
    Uri uri, {
    Duration timeout = const Duration(seconds: 12),
    int maxBytes = 2 * 1024 * 1024,
    bool Function(Uri uri)? allowUri,
  }) {
    fetchCalls += 1;
    return onFetch(uri);
  }
}

class _FakePackageDownloader extends PluginPackageDownloader {
  _FakePackageDownloader() : super(downloader: ArtifactDownloader());

  final Map<String, List<int>> byUrl = <String, List<int>>{};
  List<int>? fallback;
  int calls = 0;
  File? lastFile;

  Future<DownloadedArtifact> _emit(
    List<int> bytes,
    ArtifactProgressCallback onProgress,
  ) async {
    calls += 1;
    onProgress(0, bytes.length);
    onProgress(bytes.length, bytes.length);
    final dir = await Directory.systemTemp.createTemp('ks-dist-ui-');
    final file = File('${dir.path}/package.mplugin');
    await file.writeAsBytes(bytes);
    lastFile = file;
    return DownloadedArtifact(
      file: file,
      sha256Hex: sha256.convert(bytes).toString(),
      size: bytes.length,
    );
  }

  @override
  Future<DownloadedArtifact> downloadFromUrl(
    String rawUrl, {
    required ArtifactProgressCallback onProgress,
    required bool Function() isCancelled,
    bool allowHttp = false,
    String? preferredFileName,
  }) {
    final bytes = byUrl[rawUrl] ?? fallback;
    if (bytes == null) {
      throw const PluginException('network', '测试未配置下载内容');
    }
    return _emit(bytes, onProgress);
  }

  @override
  Future<DownloadedArtifact> downloadVerified({
    required String pluginId,
    required List<String> urls,
    required String expectedSha256,
    required ArtifactProgressCallback onProgress,
    required bool Function() isCancelled,
    bool allowHttp = false,
  }) {
    for (final url in urls) {
      final bytes = byUrl[url] ?? fallback;
      if (bytes != null) return _emit(bytes, onProgress);
    }
    throw const PluginException('network', '测试未配置下载内容');
  }
}

class _UiHarness {
  _UiHarness({
    MemoryKeyValueStore? sharedKv,
    MemoryPluginStorageFs? sharedFs,
    Map<String, PluginActivation>? activations,
    List<Override> extraOverrides = const <Override>[],
    bool seedExpandedGroups = true,
  }) : kv = sharedKv ?? MemoryKeyValueStore(),
       fs = sharedFs ?? MemoryPluginStorageFs() {
    if (seedExpandedGroups &&
        !kv.values.containsKey('kesong.plugins.group_expansion.v1')) {
      kv.values['kesong.plugins.group_expansion.v1'] = jsonEncode(
        <String, dynamic>{'account': true, 'source': true},
      );
    }
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        pluginStorageFsProvider.overrideWithValue(fs),
        pluginHostProvider.overrideWithValue(host),
        pluginSecretsStoreProvider.overrideWithValue(MemoryPluginSecrets()),
        pluginFileReaderProvider.overrideWithValue((path) async {
          final custom = fileBytes;
          if (custom != null) return Uint8List.fromList(custom);
          return packTestPlugin(samplePluginFiles());
        }),
        pluginDeviceInfoProvider.overrideWithValue(
          const PluginDeviceInfo(
            platform: 'android',
            osVersion: '15',
            language: 'zh-Hans',
            appVersion: '1.1.0',
          ),
        ),
        pluginRuntimeFactoryProvider.overrideWithValue(
          () => FakePluginRuntime(
            activation: _helloActivation(),
            activationByPluginId: (id) => activations?[id],
          ),
        ),
        defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
        ...extraOverrides,
      ],
    );
  }

  final MemoryKeyValueStore kv;
  final MemoryPluginStorageFs fs;
  final _FakeHost host = _FakeHost();
  late final ProviderContainer container;

  /// 设置后，安装流程读到的插件包字节（不设则给一份合法 hello-music 包）。
  List<int>? fileBytes;

  PluginManagerNotifier get manager =>
      container.read(pluginManagerProvider.notifier);

  PluginManagerState get state => container.read(pluginManagerProvider);

  Future<void> installAndEnable() async {
    await manager.bootstrap();
    final staged = await manager.stageFromBytes(
      packTestPlugin(samplePluginFiles()),
    );
    final record = await manager.installStaged(staged);
    await manager.enablePlugin(record.id);
  }

  void dispose() {
    container.dispose();
  }
}

ThemeData _theme(KesongThemeStyle style, Brightness brightness) =>
    kesongThemeFor(style, brightness);

ThemeData get _defaultTheme => _theme(KesongThemeStyle.cream, Brightness.light);

Widget _wrap(ProviderContainer container, Widget home, {ThemeData? theme}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(theme: theme ?? _defaultTheme, home: home),
  );
}

Widget _wrapRouter(
  ProviderContainer container,
  GoRouter router, {
  ThemeData? theme,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      routerConfig: router,
      theme: theme ?? _defaultTheme,
    ),
  );
}

GoRouter _pluginRouter({String initial = '/plugins'}) {
  return GoRouter(
    initialLocation: initial,
    routes: <RouteBase>[
      GoRoute(
        path: '/plugins',
        builder: (context, state) => const PluginsPage(),
        routes: <RouteBase>[
          GoRoute(
            path: ':id',
            builder: (context, state) =>
                PluginDetailPage(pluginId: state.pathParameters['id'] ?? ''),
          ),
        ],
      ),
    ],
  );
}

Future<void> _setSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(412, 915));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

/// 等待真实文件 IO 完成并渲染出目标内容（最多约 7 秒假时钟 + 1.2 秒真实等待）。
Future<void> _waitFor(
  WidgetTester tester,
  Finder target, {
  int tries = 60,
}) async {
  for (var i = 0; i < tries; i++) {
    await tester.pump(const Duration(milliseconds: 60));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 60));
    if (target.evaluate().isNotEmpty) break;
  }
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pump();
  // 目标出现后可能仍有真实文件 IO（如安装完成后清理临时包）在进行；
  // 给异步清理留出真实时间，避免后续 pumpAndSettle 卡在忙碌指示器上。
  for (var i = 0; i < 60; i++) {
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
  await tester.pump();
}

Future<void> _scrollTo(
  WidgetTester tester,
  Finder finder, {
  double delta = 220,
}) async {
  await tester.scrollUntilVisible(
    finder,
    delta,
    scrollable: find.byType(Scrollable).first,
    maxScrolls: 60,
  );
  await tester.pumpAndSettle();
}

void main() {
  test('插件角色标签区分账号 / 音源 / 补源', () {
    expect(pluginRoleLabel(PluginManifest.parse(sampleManifestMap())), '音源插件');
    final accountSource = sampleManifestMap(
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'kugou',
          'name': '酷狗音乐',
          'shortName': '酷狗',
          'requires': <String>[
            'auth@1',
            'search@1',
            'playback.audio@1',
            'lyrics@1',
            'library@1',
          ],
        },
      ],
    );
    expect(
      pluginRoleLabel(
        PluginManifest.parse(accountSource, allowReservedSourceIds: true),
      ),
      '账号 · 音源',
    );
    final supplement = sampleManifestMap(
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'vkeys',
          'name': 'vkeys',
          'shortName': 'vkeys',
          'requires': <String>['playback.audio@1'],
        },
      ],
    );
    expect(
      pluginRoleLabel(
        PluginManifest.parse(supplement, allowReservedSourceIds: true),
      ),
      '音源补源',
    );
  });

  test('最高音质徽标按声明取最高档，未知/空声明不显示', () {
    expect(pluginQualityBadgeLabel(const <String>[]), isNull);
    expect(pluginQualityBadgeLabel(const <String>['unknown']), isNull);
    expect(pluginQualityBadgeLabel(const <String>['standard']), '最高标准');
    expect(
      pluginQualityBadgeLabel(const <String>['standard', 'high']),
      '最高 320K',
    );
    expect(
      pluginQualityBadgeLabel(const <String>['standard', 'high', 'lossless']),
      '最高无损',
    );
    expect(
      pluginQualityBadgeLabel(const <String>['lossless', 'standard']),
      '最高无损',
    );
  });

  test('插件曲库说明按官方插件列出支持的曲库，未知插件不显示', () {
    final expected = <String, String>{
      'kesong-kugou': '酷狗',
      'kesong-qq': 'QQ 音乐',
      'kesong-haitang': '酷我',
      'kesong-vkeys': 'QQ 音乐',
      'kesong-qqbackup': 'QQ 音乐',
      'kesong-jbsou': 'QQ 音乐 / 网易云 / 酷狗 / 酷我',
      'kesong-buguyy': 'QQ 音乐 / 网易云 / 酷狗 / 酷我',
      'kesong-mitu': 'QQ 音乐 / 网易云 / 酷狗 / 酷我',
    };
    for (final entry in expected.entries) {
      expect(pluginLibraryLabel(null, pluginId: entry.key), entry.value);
      expect(
        pluginLibraryLabel(
          PluginManifest.parse(
            _pluginManifestMap(
              id: entry.key,
              name: entry.key,
              sourceId: entry.key.substring('kesong-'.length),
              requires: <String>['playback.audio@1'],
            ),
            allowReservedSourceIds: true,
          ),
        ),
        entry.value,
      );
    }
    expect(
      pluginLibraryLabel(PluginManifest.parse(sampleManifestMap())),
      isNull,
    );
    expect(
      pluginLibraryLabel(
        PluginManifest.parse(sampleManifestMap()),
        pluginId: 'hello-music',
      ),
      isNull,
    );
  });

  test('插件图标按插件 id 与来源匹配专属资源，未知插件保留兜底', () {
    final cases = <(String, String, List<String>, String)>[
      (
        'kesong-kugou',
        'kugou',
        <String>['auth@1', 'search@1', 'playback.audio@1', 'lyrics@1'],
        'assets/branding/accounts/kugou.webp',
      ),
      (
        'kesong-qq',
        'qq',
        <String>['auth@1', 'search@1', 'playback.audio@1', 'lyrics@1'],
        'assets/branding/accounts/qq.webp',
      ),
      (
        'kesong-haitang',
        'haitang',
        <String>['playback.audio@1'],
        'assets/branding/plugins/haitang.webp',
      ),
      (
        'kesong-vkeys',
        'vkeys',
        <String>['playback.audio@1'],
        'assets/branding/plugins/vkeys.webp',
      ),
      (
        'kesong-qqbackup',
        'qqbackup',
        <String>['playback.audio@1'],
        'assets/branding/plugins/qqbackup.webp',
      ),
      (
        'kesong-jbsou',
        'jbsou',
        <String>['playback.audio@1'],
        'assets/branding/plugins/jbsou.webp',
      ),
      (
        'kesong-buguyy',
        'buguyy',
        <String>['playback.audio@1'],
        'assets/branding/plugins/buguyy.webp',
      ),
      (
        'kesong-mitu',
        'mitu',
        <String>['playback.audio@1'],
        'assets/branding/plugins/mitu.webp',
      ),
    ];
    for (final (id, sourceId, requires, asset) in cases) {
      final manifest = PluginManifest.parse(
        _pluginManifestMap(
          id: id,
          name: id,
          sourceId: sourceId,
          requires: requires,
        ),
        allowReservedSourceIds: true,
      );
      expect(pluginIconAsset(manifest), asset, reason: id);
    }
    final fallback = PluginManifest.parse(sampleManifestMap());
    expect(pluginIconAsset(fallback), isNull);
    expect(
      pluginIconAsset(fallback, pluginId: 'kesong-qq'),
      'assets/branding/accounts/qq.webp',
    );
  });

  testWidgets('插件页每个插件显示专属图标，详情页复用同一图标', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final defs = <(String, String, String, List<String>, String)>[
      (
        'kesong-kugou',
        '酷狗音乐',
        'demo-kugou',
        <String>['auth@1', 'search@1', 'playback.audio@1', 'lyrics@1'],
        'assets/branding/accounts/kugou.webp',
      ),
      (
        'kesong-qq',
        'QQ 音乐',
        'demo-qq',
        <String>['auth@1', 'search@1', 'playback.audio@1', 'lyrics@1'],
        'assets/branding/accounts/qq.webp',
      ),
      (
        'kesong-haitang',
        '海棠补源',
        'demo-haitang',
        <String>['playback.audio@1'],
        'assets/branding/plugins/haitang.webp',
      ),
      (
        'kesong-vkeys',
        'vkeys 补源',
        'demo-vkeys',
        <String>['playback.audio@1'],
        'assets/branding/plugins/vkeys.webp',
      ),
      (
        'kesong-qqbackup',
        'QQ 音乐补源',
        'demo-qqbackup',
        <String>['playback.audio@1'],
        'assets/branding/plugins/qqbackup.webp',
      ),
      (
        'kesong-jbsou',
        '煎饼搜补源',
        'demo-jbsou',
        <String>['playback.audio@1'],
        'assets/branding/plugins/jbsou.webp',
      ),
      (
        'kesong-buguyy',
        '布谷补源',
        'demo-buguyy',
        <String>['playback.audio@1'],
        'assets/branding/plugins/buguyy.webp',
      ),
      (
        'kesong-mitu',
        '米兔补源',
        'demo-mitu',
        <String>['playback.audio@1'],
        'assets/branding/plugins/mitu.webp',
      ),
    ];
    for (final (id, name, sourceId, requires, _) in defs) {
      final staged = await harness.manager.stageFromBytes(
        packTestPlugin(
          samplePluginFiles(
            manifest: _pluginManifestMap(
              id: id,
              name: name,
              sourceId: sourceId,
              requires: requires,
            ),
          ),
        ),
      );
      await harness.manager.installStaged(staged);
    }

    Finder imageWithAsset(String asset) => find.byWidgetPredicate(
      (widget) => widget is Image && assetNameOf(widget.image) == asset,
    );

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    for (final (id, _, _, _, asset) in defs) {
      expect(imageWithAsset(asset), findsOneWidget, reason: id);
    }
    expect(find.text('支持曲库：QQ 音乐 / 网易云 / 酷狗 / 酷我'), findsNWidgets(3));
    expect(
      find.byKey(const ValueKey<String>('plugin-libraries-kesong-jbsou')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('plugin-libraries-kesong-mitu')),
          )
          .data,
      '支持曲库：QQ 音乐 / 网易云 / 酷狗 / 酷我',
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('plugin-libraries-kesong-jbsou')),
          )
          .maxLines,
      2,
    );
    expect(find.text('支持曲库：酷我'), findsOneWidget);
    // 音源分组已经说明大类，行内不再显示「音源补源 / 音源插件」角色徽标。
    expect(find.text('音源补源'), findsNothing);

    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        _pluginRouter(initial: '/plugins/kesong-haitang'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      imageWithAsset('assets/branding/plugins/haitang.webp'),
      findsOneWidget,
    );
  });

  testWidgets('插件行与详情页显示最高音质徽标', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness(
      activations: <String, PluginActivation>{
        _pluginId: _helloActivation(
          qualities: const <String>['standard', 'high', 'lossless'],
        ),
      },
    );
    addTearDown(harness.dispose);
    await harness.installAndEnable();

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    final rowBadge = find.byKey(
      const ValueKey<String>('plugin-quality-hello-music'),
    );
    expect(rowBadge, findsOneWidget);
    expect(tester.widget<PluginQualityBadge>(rowBadge).label, '最高无损');
    expect(find.text('最高无损'), findsOneWidget);

    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        _pluginRouter(initial: '/plugins/hello-music'),
      ),
    );
    await tester.pumpAndSettle();
    final detailBadge = find.byKey(
      const ValueKey<String>('plugin-detail-quality-hello-music'),
    );
    expect(detailBadge, findsOneWidget);
    expect(tester.widget<PluginQualityBadge>(detailBadge).label, '最高无损');
    expect(find.text('最高无损'), findsOneWidget);
  });

  testWidgets('停用并重启后仍保留音质徽标', (tester) async {
    await _setSurface(tester);
    final kv = MemoryKeyValueStore();
    final fs = MemoryPluginStorageFs();
    final first = _UiHarness(sharedKv: kv, sharedFs: fs);
    await first.installAndEnable();
    expect(first.state.entry(_pluginId)!.record.qualities, <String>[
      'standard',
    ]);
    await first.manager.disablePlugin(_pluginId);
    expect(first.state.entry(_pluginId)!.record.qualities, <String>[
      'standard',
    ]);
    first.dispose();

    final second = _UiHarness(sharedKv: kv, sharedFs: fs);
    addTearDown(second.dispose);
    await second.manager.bootstrap();
    final entry = second.state.entry(_pluginId)!;
    expect(entry.record.enabled, isFalse);
    expect(entry.record.qualities, <String>['standard']);

    await tester.pumpWidget(_wrap(second.container, const PluginsPage()));
    await tester.pumpAndSettle();
    expect(find.text('已停用'), findsOneWidget);
    expect(find.text('最高标准'), findsOneWidget);
  });

  testWidgets('插件页加载中显示骨架；空态显示安全说明与从文件安装入口', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pump();

    expect(find.text('插件'), findsOneWidget);
    expect(find.text('账号插件管登录与云端，音源插件管搜索与播放'), findsOneWidget);
    expect(find.text('正在读取已安装插件…'), findsWidgets);
    expect(find.text('还没有安装插件'), findsNothing);

    await harness.manager.bootstrap();
    await tester.pumpAndSettle();

    expect(find.text('正在读取已安装插件…'), findsNothing);
    expect(find.text('还没有安装插件'), findsOneWidget);
    expect(find.text(PluginSafetyNotice.text), findsOneWidget);
    expect(find.text('从文件安装'), findsWidgets);
    expect(find.text('想要新音源？先从文件、网址或插件源里挑一个插件包吧。'), findsOneWidget);

    // 琉璃果冻深色主题下同样可渲染。
    await tester.pumpWidget(
      _wrap(
        harness.container,
        const PluginsPage(),
        theme: _theme(KesongThemeStyle.jelly, Brightness.dark),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('还没有安装插件'), findsOneWidget);
  });

  testWidgets('从文件安装：确认弹层展示清单/权限/域名/风险文案，默认焦点在取消，确认后安装并启用', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    harness.host.nextFile = const PickedPluginFile(
      path: '/tmp/hello-music-1.0.0.mplugin',
      name: 'hello-music-1.0.0.mplugin',
      size: 2797,
    );

    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        _pluginRouter(),
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('plugins-install-from-file')),
    );
    await _waitFor(tester, find.text('安装并启用'));

    expect(find.text('安装插件'), findsOneWidget);
    expect(find.text('iTunes 试听'), findsOneWidget);
    expect(find.text('v1.0.0'), findsOneWidget);
    expect(find.text('ID hello-music'), findsOneWidget);
    expect(find.text('来源：文件'), findsOneWidget);
    expect(find.text('未签名'), findsOneWidget);
    expect(find.text('访问网络'), findsOneWidget);
    expect(find.text('本机存储'), findsOneWidget);
    expect(find.text('itunes.apple.com'), findsOneWidget);
    expect(find.text('*.apple.com'), findsOneWidget);
    expect(find.text('主要能力'), findsNothing);
    expect(find.text('搜索'), findsOneWidget);
    expect(find.text('取流'), findsOneWidget);
    expect(find.text('歌词'), findsOneWidget);
    expect(find.text('插件是第三方代码，运行在你的设备上。只安装来自可信作者的插件。'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'plugin-install-cancel',
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('plugin-install-confirm')),
    );
    await _waitFor(tester, find.text('运行中'));
    await tester.pumpAndSettle();

    expect(find.text('安装并启用'), findsNothing);
    expect(find.text('iTunes 试听'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    final entry = harness.state.entry(_pluginId)!;
    expect(entry.record.enabled, isTrue);
    expect(entry.status, PluginStatus.running);
  });

  testWidgets('已签名插件：安装确认与详情页显示签名状态', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    harness.fileBytes = packTestPlugin(
      await signTestPluginFiles(
        samplePluginFiles(),
        seed: kTestSigningSeed,
        keyId: 'third-party-v1',
      ),
    );
    harness.host.nextFile = const PickedPluginFile(
      path: '/tmp/hello-music-signed.mplugin',
      name: 'hello-music-signed.mplugin',
      size: 3210,
    );
    await harness.manager.bootstrap();
    final router = _pluginRouter();
    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        router,
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('plugins-install-from-file')),
    );
    await _waitFor(tester, find.text('安装并启用'));
    expect(find.text('已验签'), findsOneWidget);
    expect(find.text('未签名'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('plugin-install-confirm')),
    );
    await _waitFor(tester, find.text('运行中'));
    await tester.pumpAndSettle();
    final entry = harness.state.entry(_pluginId)!;
    expect(entry.record.signer?.keyId, 'third-party-v1');

    router.go('/plugins/$_pluginId');
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('来源与安装信息'));
    expect(find.text('已验签（third-party-v1）'), findsOneWidget);
  });

  testWidgets('安装确认弹层取消：不安装，暂存目录被清理', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    harness.host.nextFile = const PickedPluginFile(
      path: '/tmp/hello-music-1.0.0.mplugin',
      name: 'hello-music-1.0.0.mplugin',
      size: 2797,
    );
    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('plugins-install-from-file')),
    );
    await _waitFor(tester, find.text('安装并启用'));
    expect(find.text('安装并启用'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('plugin-install-cancel')),
    );
    await _waitFor(tester, find.text('还没有安装插件'));
    await tester.pumpAndSettle();

    expect(find.text('安装并启用'), findsNothing);
    expect(harness.state.entries, isEmpty);
    expect(
      harness.fs.files.keys.where((path) => path.contains('.staging')),
      isEmpty,
    );
    expect(find.text('还没有安装插件'), findsOneWidget);
  });

  testWidgets('解析失败：弹层显示错误码与原因，可重试或关闭', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    harness.fileBytes = utf8.encode('this is not a zip package');
    harness.host.nextFile = const PickedPluginFile(
      path: '/tmp/broken.mplugin',
      name: 'broken.mplugin',
      size: 25,
    );
    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('plugins-install-from-file')),
    );
    await _waitFor(tester, find.text('无法安装这个插件包'));

    expect(find.text('无法安装这个插件包'), findsOneWidget);
    expect(find.textContaining('错误码：'), findsOneWidget);
    expect(find.textContaining('broken.mplugin'), findsOneWidget);
    expect(find.widgetWithText(KesongPrimaryButton, '重试'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('plugin-install-confirm')),
      findsNothing,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('plugin-install-cancel')),
    );
    await _waitFor(tester, find.text('还没有安装插件'));
    await tester.pumpAndSettle();
    expect(find.text('无法安装这个插件包'), findsNothing);
    expect(harness.state.entries, isEmpty);
  });

  testWidgets('列表行：开关停用/启用、菜单重新加载与卸载', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.installAndEnable();
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    expect(find.text('iTunes 试听'), findsOneWidget);
    expect(find.textContaining('v1.0.0'), findsOneWidget);
    expect(find.textContaining('Kesong'), findsOneWidget);
    expect(find.textContaining('来源：文件'), findsOneWidget);
    expect(find.text('音源插件'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('已安装'), findsOneWidget);
    expect(find.textContaining('支持曲库：'), findsNothing);

    // 停用。
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.disabled);
    expect(harness.state.entry(_pluginId)?.record.enabled, isFalse);
    expect(find.text('已停用'), findsOneWidget);

    // 启用。
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);
    expect(find.text('运行中'), findsOneWidget);

    // 菜单 → 重新加载。
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);

    // 菜单 → 卸载 → 确认。
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('卸载'));
    await tester.pumpAndSettle();
    expect(find.text('卸载「iTunes 试听」？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '卸载'));
    await tester.pumpAndSettle();

    expect(harness.state.entries, isEmpty);
    expect(find.text('还没有安装插件'), findsOneWidget);
  });

  testWidgets('插件页分组：账号插件与音源插件分开展示，互不串组', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness(
      activations: <String, PluginActivation>{
        'account-demo': _accountActivation(),
      },
    );
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final accountStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles(manifest: _accountManifestMap())),
    );
    final accountRecord = await harness.manager.installStaged(accountStaged);
    await harness.manager.enablePlugin(accountRecord.id);
    final sourceStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles()),
    );
    final sourceRecord = await harness.manager.installStaged(sourceStaged);
    await harness.manager.enablePlugin(sourceRecord.id);
    expect(harness.state.entries.length, 2);

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    final accountSection = find.byKey(
      const ValueKey<String>('plugins-section-account'),
    );
    final sourceSection = find.byKey(
      const ValueKey<String>('plugins-section-source'),
    );
    expect(accountSection, findsOneWidget);
    expect(sourceSection, findsOneWidget);
    // 账号组：标题「账号插件」+ 行内角色徽标「账号插件」，只包含账号插件。
    expect(
      find.descendant(of: accountSection, matching: find.text('账号插件')),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('酷狗账号')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    // 音源组：标题「音源插件」，行内不再重复角色徽标，只包含音源插件。
    expect(
      find.descendant(of: sourceSection, matching: find.text('音源插件')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('酷狗账号')),
      findsNothing,
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );
  });

  testWidgets('插件页分组：只装音源插件时账号分组显示空组说明', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.installAndEnable();

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    final accountSection = find.byKey(
      const ValueKey<String>('plugins-section-account'),
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('运行中 0/0')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: accountSection,
        matching: find.text('还没有账号插件，账号登录与云端歌单由它提供'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    final sourceSection = find.byKey(
      const ValueKey<String>('plugins-section-source'),
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsOneWidget,
    );

    // 空组也可以收起，收起后空组说明隐藏，标题仍保留运行统计。
    final accountToggle = find.byKey(
      const ValueKey<String>('plugins-group-toggle-account'),
    );
    await tester.tap(accountToggle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: accountSection,
        matching: find.text('还没有账号插件，账号登录与云端歌单由它提供'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('运行中 0/0')),
      findsOneWidget,
    );
    await tester.tap(accountToggle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: accountSection,
        matching: find.text('还没有账号插件，账号登录与云端歌单由它提供'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('插件页分组：只装账号插件时音源分组显示空组说明', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness(
      activations: <String, PluginActivation>{
        'account-demo': _accountActivation(),
      },
    );
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final staged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles(manifest: _accountManifestMap())),
    );
    final record = await harness.manager.installStaged(staged);
    await harness.manager.enablePlugin(record.id);

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    final sourceSection = find.byKey(
      const ValueKey<String>('plugins-section-source'),
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('运行中 0/0')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: sourceSection,
        matching: find.text('还没有音源插件，搜索、取流与歌词由它提供'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('酷狗账号')),
      findsNothing,
    );
    final accountSection = find.byKey(
      const ValueKey<String>('plugins-section-account'),
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('酷狗账号')),
      findsOneWidget,
    );
  });

  testWidgets('插件页分组：账号与音源分组可分别展开收起，状态重开后保持', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness(
      activations: <String, PluginActivation>{
        'account-demo': _accountActivation(),
      },
    );
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final accountStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles(manifest: _accountManifestMap())),
    );
    final accountRecord = await harness.manager.installStaged(accountStaged);
    await harness.manager.enablePlugin(accountRecord.id);
    final sourceStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles()),
    );
    final sourceRecord = await harness.manager.installStaged(sourceStaged);
    await harness.manager.enablePlugin(sourceRecord.id);

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    final accountSection = find.byKey(
      const ValueKey<String>('plugins-section-account'),
    );
    final sourceSection = find.byKey(
      const ValueKey<String>('plugins-section-source'),
    );
    final accountToggle = find.byKey(
      const ValueKey<String>('plugins-group-toggle-account'),
    );
    final sourceToggle = find.byKey(
      const ValueKey<String>('plugins-group-toggle-source'),
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('酷狗账号')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsOneWidget,
    );

    await tester.tap(accountToggle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: accountSection, matching: find.text('酷狗账号')),
      findsNothing,
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsOneWidget,
    );
    final firstStored = jsonDecode(
      harness.kv.values['kesong.plugins.group_expansion.v1']!,
    ) as Map<String, dynamic>;
    expect(firstStored['account'], isFalse);
    expect(firstStored['source'], isTrue);

    await tester.tap(sourceToggle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );

    // 重新打开插件页：两个分组仍保持收起，标题统计不受影响。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: accountSection, matching: find.text('酷狗账号')),
      findsNothing,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );

    // 只展开账号分组，音源分组继续保持收起。
    await tester.tap(
      find.byKey(const ValueKey<String>('plugins-group-toggle-account')),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: accountSection, matching: find.text('酷狗账号')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    final secondStored = jsonDecode(
      harness.kv.values['kesong.plugins.group_expansion.v1']!,
    ) as Map<String, dynamic>;
    expect(secondStored['account'], isTrue);
    expect(secondStored['source'], isFalse);
  });

  testWidgets('插件页分组：首次进入默认收起音源分组，账号分组保持展开', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness(
      seedExpandedGroups: false,
      activations: <String, PluginActivation>{
        'account-demo': _accountActivation(),
      },
    );
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final accountStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles(manifest: _accountManifestMap())),
    );
    final accountRecord = await harness.manager.installStaged(accountStaged);
    await harness.manager.enablePlugin(accountRecord.id);
    final sourceStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles()),
    );
    final sourceRecord = await harness.manager.installStaged(sourceStaged);
    await harness.manager.enablePlugin(sourceRecord.id);

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    final accountSection = find.byKey(
      const ValueKey<String>('plugins-section-account'),
    );
    final sourceSection = find.byKey(
      const ValueKey<String>('plugins-section-source'),
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('酷狗账号')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('plugins-group-toggle-source')),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsOneWidget,
    );
    final stored = jsonDecode(
      harness.kv.values['kesong.plugins.group_expansion.v1']!,
    ) as Map<String, dynamic>;
    expect(stored['account'], isTrue);
    expect(stored['source'], isTrue);
  });

  testWidgets('插件页分组：展开状态损坏或字段异常时安全回退默认状态', (tester) async {
    await _setSurface(tester);
    final kv = MemoryKeyValueStore();
    kv.values['kesong.plugins.group_expansion.v1'] = '{broken';
    final harness = _UiHarness(sharedKv: kv);
    addTearDown(harness.dispose);
    await harness.installAndEnable();

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    final sourceSection = find.byKey(
      const ValueKey<String>('plugins-section-source'),
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await kv.setString(
      'kesong.plugins.group_expansion.v1',
      jsonEncode(<String, dynamic>{'account': 'bad', 'source': false}),
    );
    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );
    final accountSection = find.byKey(
      const ValueKey<String>('plugins-section-account'),
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('运行中 0/0')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: accountSection,
        matching: find.text('还没有账号插件，账号登录与云端歌单由它提供'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('插件页分组：有更新时标题栏显示可更新数量，收起分组后仍保留', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness(
      activations: <String, PluginActivation>{
        'account-demo': _accountActivation(),
      },
      extraOverrides: [pluginClockProvider.overrideWithValue(() => 1000)],
    );
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final accountStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles(manifest: _accountManifestMap())),
    );
    final accountRecord = await harness.manager.installStaged(accountStaged);
    await harness.manager.enablePlugin(accountRecord.id);
    final sourceStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles()),
    );
    final sourceRecord = await harness.manager.installStaged(sourceStaged);
    await harness.manager.enablePlugin(sourceRecord.id);

    const sourceUrl = 'https://example.com/update-source.json';
    final store = PluginSourceStore(store: harness.kv, nowMs: () => 1000);
    await store.add(sourceUrl, name: '测试源');
    await store.markFetch(sourceUrl, fetchedAt: 1000);
    final index = parsePluginSourceIndex(
      jsonEncode(<String, dynamic>{
        'schema': 1,
        'name': '测试源',
        'plugins': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': _pluginId,
            'version': '1.0.2',
            'url': 'https://example.com/$_pluginId-1.0.2.mplugin',
            'sha256': 'a' * 64,
            'name': 'iTunes 试听',
          },
          <String, dynamic>{
            'id': 'account-demo',
            'version': '1.0.1',
            'url': 'https://example.com/account-demo-1.0.1.mplugin',
            'sha256': 'b' * 64,
            'name': '酷狗账号',
          },
        ],
      }),
      sourceUrl: sourceUrl,
    );
    await store.saveIndexes(<String, PluginSourceIndex>{sourceUrl: index});

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    final accountSection = find.byKey(
      const ValueKey<String>('plugins-section-account'),
    );
    final sourceSection = find.byKey(
      const ValueKey<String>('plugins-section-source'),
    );
    expect(
      find.descendant(of: accountSection, matching: find.text('可更新 1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('可更新 1')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('plugins-group-toggle-source')),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('可更新 1')),
      findsOneWidget,
    );
  });

  testWidgets('安装与管理：默认折叠，从网址安装与插件源可分别展开和收起', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.installAndEnable();

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();

    expect(find.text('安装与管理'), findsOneWidget);
    await _scrollTo(tester, find.text('从网址安装'));
    expect(find.text('从文件安装'), findsOneWidget);
    expect(find.text('插件源'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('plugins-url-input')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('plugin-source-url-input')),
      findsNothing,
    );

    final urlToggle = find.byKey(const ValueKey<String>('plugins-url-toggle'));
    await _scrollTo(tester, urlToggle);
    await tester.tap(urlToggle);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('plugins-url-input')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('plugin-source-url-input')),
      findsNothing,
    );
    // 再点一次收起，输入框从组件树上移除。
    await _scrollTo(tester, urlToggle);
    await tester.tap(urlToggle);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('plugins-url-input')),
      findsNothing,
    );

    final sourcesToggle = find.byKey(
      const ValueKey<String>('plugins-sources-toggle'),
    );
    await _scrollTo(tester, sourcesToggle);
    await tester.tap(sourcesToggle);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('plugin-source-url-input')),
      findsOneWidget,
    );
    expect(find.text('还没有添加插件源。'), findsOneWidget);
    await _scrollTo(tester, sourcesToggle);
    await tester.tap(sourcesToggle);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('plugin-source-url-input')),
      findsNothing,
    );
  });

  testWidgets('列表行：摘要不一致时显示「需重新确认」，点开关给出提示', (tester) async {
    await _setSurface(tester);
    final kv = MemoryKeyValueStore();
    final fs = MemoryPluginStorageFs();
    final first = _UiHarness(sharedKv: kv, sharedFs: fs);
    await first.installAndEnable();
    first.dispose();

    await fs.writeBytes(
      '/mem/kesong-plugins/$_pluginId/index.js',
      utf8.encode('// 被改动过的脚本'),
    );

    final second = _UiHarness(sharedKv: kv, sharedFs: fs);
    addTearDown(second.dispose);
    await second.manager.bootstrap();
    expect(second.state.entry(_pluginId)?.digestMismatch, isTrue);

    await tester.pumpWidget(_wrap(second.container, const PluginsPage()));
    await tester.pumpAndSettle();

    expect(find.text('需重新确认'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('文件已变化，请先进入详情页重新确认'), findsOneWidget);
  });

  testWidgets('详情页：信息展示、启停、重新加载、清数据、日志、外链与卸载', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.installAndEnable();

    final router = _pluginRouter(initial: '/plugins/$_pluginId');
    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        router,
        theme: _theme(KesongThemeStyle.jelly, Brightness.light),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('iTunes 试听'), findsWidgets);
    expect(find.textContaining('hello-music · v1.0.0'), findsWidgets);
    expect(find.textContaining('示例插件：使用公开的 iTunes Search API'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);

    // 外链通过宿主打开。
    await _scrollTo(tester, find.text('主页'), delta: 120);
    await tester.tap(find.text('主页'));
    await tester.pump();
    expect(harness.host.openedUrls, <String>[
      'https://example.com/hello-music',
    ]);

    await _scrollTo(tester, find.text('iTunes 试听（hello-music）'));
    expect(find.text('平台与能力'), findsOneWidget);
    expect(find.text('iTunes 试听（hello-music）'), findsOneWidget);

    await _scrollTo(tester, find.text('权限与域名'));
    expect(find.text('访问网络'), findsOneWidget);
    expect(find.text('本机存储'), findsOneWidget);
    expect(find.text('itunes.apple.com'), findsOneWidget);
    expect(find.text('*.apple.com'), findsOneWidget);

    await _scrollTo(tester, find.text('来源与安装信息'));
    expect(find.text('未签名'), findsOneWidget);
    final entry = harness.state.entry(_pluginId)!;
    final digestShort = entry.record.approvedDigest.substring(0, 12);
    expect(find.text('$digestShort…'), findsOneWidget);

    await _scrollTo(tester, find.text('还没有日志'));
    expect(find.text('还没有日志'), findsOneWidget);

    // 停用 / 启用。
    await _scrollTo(tester, find.text('停用插件'), delta: -120);
    await tester.tap(find.widgetWithText(KesongPrimaryButton, '停用插件'));
    await tester.pumpAndSettle();
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.disabled);
    expect(find.widgetWithText(KesongPrimaryButton, '启用插件'), findsOneWidget);

    await tester.tap(find.widgetWithText(KesongPrimaryButton, '启用插件'));
    await tester.pumpAndSettle();
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);
    expect(find.widgetWithText(KesongPrimaryButton, '停用插件'), findsOneWidget);

    // 重新加载。
    await tester.tap(find.widgetWithText(KesongGhostButton, '重新加载'));
    await tester.pumpAndSettle();
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);

    // 清除数据（二次确认）。
    await _scrollTo(tester, find.widgetWithText(KesongGhostButton, '清除数据'));
    await tester.tap(find.widgetWithText(KesongGhostButton, '清除数据'));
    await tester.pumpAndSettle();
    expect(find.text('清除插件数据？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '清除'));
    await tester.pumpAndSettle();
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);

    // 写入日志 → 刷新 → 高亮展示 → 清空。
    await harness.manager.logsFor(_pluginId);
    final repo = harness.container.read(pluginRepositoryProvider);
    await repo.appendLog(_pluginId, level: 'warn', message: '试听地址过期，已刷新');
    await _scrollTo(tester, find.byTooltip('刷新日志'));
    await tester.tap(find.byTooltip('刷新日志'));
    await tester.pumpAndSettle();
    expect(find.text('试听地址过期，已刷新'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '清空'));
    await tester.pumpAndSettle();
    expect(find.text('还没有日志'), findsOneWidget);
    expect(find.text('试听地址过期，已刷新'), findsNothing);

    // 卸载（二次确认）→ 回到插件列表空态。
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('plugin-detail-uninstall')),
      delta: -120,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('plugin-detail-uninstall')),
    );
    await tester.pumpAndSettle();
    expect(find.text('卸载「iTunes 试听」？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '卸载'));
    await tester.pumpAndSettle();
    expect(harness.state.entries, isEmpty);
    expect(find.text('还没有安装插件'), findsOneWidget);
  });

  testWidgets('详情页：摘要失配显示「需重新确认」，重新确认后保持停用', (tester) async {
    await _setSurface(tester);
    final kv = MemoryKeyValueStore();
    final fs = MemoryPluginStorageFs();
    final first = _UiHarness(sharedKv: kv, sharedFs: fs);
    await first.installAndEnable();
    final oldDigest = first.state.entry(_pluginId)!.record.approvedDigest;
    first.dispose();

    await fs.writeBytes(
      '/mem/kesong-plugins/$_pluginId/index.js',
      utf8.encode('// 新内容'),
    );
    final second = _UiHarness(sharedKv: kv, sharedFs: fs);
    addTearDown(second.dispose);
    await second.manager.bootstrap();

    await tester.pumpWidget(
      _wrapRouter(
        second.container,
        _pluginRouter(initial: '/plugins/$_pluginId'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('文件已变化，需重新确认'), findsOneWidget);
    expect(find.text('需重新确认'), findsOneWidget);
    await _scrollTo(tester, find.text('启用插件'));
    expect(find.widgetWithText(KesongPrimaryButton, '启用插件'), findsOneWidget);
    await _scrollTo(
      tester,
      find.widgetWithText(TextButton, '重新确认'),
      delta: -160,
    );
    await tester.tap(find.widgetWithText(TextButton, '重新确认'));
    await tester.pumpAndSettle();

    final entry = second.state.entry(_pluginId)!;
    expect(entry.status, PluginStatus.disabled);
    expect(entry.record.enabled, isFalse);
    expect(entry.digestMismatch, isFalse);
    expect(entry.record.approvedDigest, isNot(oldDigest));
    expect(entry.record.approvedDigest, entry.record.digest);
    expect(find.text('文件已变化，需重新确认'), findsNothing);
    expect(find.text('已停用'), findsOneWidget);
    expect(find.text('已重新确认当前文件，请手动启用'), findsOneWidget);
  });

  testWidgets('详情页：未知插件给出空态并可返回插件列表', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        _pluginRouter(initial: '/plugins/not-installed'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('插件不存在'), findsOneWidget);
    await tester.tap(find.text('返回插件列表'));
    await tester.pumpAndSettle();
    expect(find.text('还没有安装插件'), findsOneWidget);
  });

  testWidgets('设置页最上方「插件与扩展」分组显示插件行并可进入插件页，副标题反映启用数量', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    final router = GoRouter(
      initialLocation: '/settings',
      routes: <RouteBase>[
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsPage(),
        ),
        GoRoute(
          path: '/plugins',
          builder: (context, state) => const PluginsPage(),
          routes: <RouteBase>[
            GoRoute(
              path: ':id',
              builder: (context, state) =>
                  PluginDetailPage(pluginId: state.pathParameters['id'] ?? ''),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        router,
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final row = find.byKey(const ValueKey<String>('settings-plugins-row'));
    expect(find.text('插件与扩展'), findsOneWidget);
    expect(row, findsOneWidget);
    expect(
      tester.getTopLeft(find.text('插件与扩展')).dy,
      lessThan(tester.getTopLeft(find.text('外观')).dy),
    );
    expect(find.text('未安装插件'), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('账号插件管登录与云端，音源插件管搜索与播放'), findsOneWidget);

    // 安装并启用一个插件后，设置页副标题显示已启用数量。
    await harness.installAndEnable();
    router.go('/settings');
    await tester.pumpAndSettle();
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('settings-plugins-row')),
      delta: 200,
    );
    expect(find.text('已启用 1 个'), findsOneWidget);
  });

  testWidgets('设置页联系区展示官方 QQ 群，点击打开官方分享链接', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    final router = GoRouter(
      initialLocation: '/settings',
      routes: <RouteBase>[
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsPage(),
        ),
      ],
    );
    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        router,
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final row = find.byKey(const ValueKey<String>('settings-qq-group-row'));
    await _scrollTo(tester, row);
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('加入 QQ 群'), findsOneWidget);
    expect(find.text('可颂音乐的面包房 · 群号 1138822027'), findsOneWidget);
    expect(find.text('版本'), findsNothing);
    expect(
      tester.getTopLeft(find.text('关于')).dy,
      lessThan(tester.getTopLeft(find.text('加入 QQ 群')).dy),
    );
    expect(
      tester.getTopLeft(find.text('加入 QQ 群')).dy,
      lessThan(tester.getTopLeft(find.text('检查更新')).dy),
    );

    await tester.tap(row);
    await tester.pump();
    expect(harness.host.openedUrls, <String>[kKesongQqGroupUrl]);
  });

  testWidgets('设置页关于卡：开源主页进入二级页，品牌线移至许可上方', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    final router = GoRouter(
      initialLocation: '/settings',
      routes: <RouteBase>[
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsPage(),
        ),
        GoRoute(
          path: '/open-source',
          builder: (context, state) => const OpenSourcePage(),
        ),
      ],
    );
    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        router,
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final openSourceRow = find.byKey(
      const ValueKey<String>('settings-open-source-row'),
    );
    await _scrollTo(tester, openSourceRow);
    // 静态「可颂音乐」行移除，品牌信息移到页脚许可上方。
    expect(find.text('可颂音乐'), findsNothing);
    expect(find.text('开源主页'), findsOneWidget);
    expect(find.text('GitHub · Gitee'), findsOneWidget);
    // 行头用主题色着色的 GitHub Octocat 轮廓，放在统一的浅色圆角徽章里。
    final openSourceIcon = find.byKey(
      const ValueKey<String>('settings-open-source-icon'),
    );
    expect(openSourceIcon, findsOneWidget);
    final openSourceImage = tester.widget<Image>(openSourceIcon);
    expect(
      assetNameOf(openSourceImage.image),
      'assets/branding/github_mark.webp',
    );
    expect(openSourceImage.color, isNotNull);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            assetNameOf(widget.image) == 'assets/branding/github.webp',
      ),
      findsNothing,
    );
    expect(
      tester.getTopLeft(find.text('加入 QQ 群')).dy,
      lessThan(tester.getTopLeft(find.text('开源主页')).dy),
    );
    expect(
      tester.getTopLeft(find.text('开源主页')).dy,
      lessThan(tester.getTopLeft(find.text('检查更新')).dy),
    );
    await _scrollTo(tester, find.text('第三方组件许可'));
    expect(find.text('可颂音乐 · Kesong Music'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('可颂音乐 · Kesong Music')).dy,
      lessThan(tester.getTopLeft(find.text('第三方组件许可')).dy),
    );

    await _scrollTo(tester, openSourceRow);
    await tester.tap(openSourceRow);
    await tester.pumpAndSettle();
    expect(find.text('源码、更新记录与问题反馈'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('open-source-github')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('open-source-gitee')),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            assetNameOf(widget.image) == 'assets/branding/github.webp',
      ),
      findsWidgets,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            assetNameOf(widget.image) == 'assets/branding/gitee.webp',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('open-source-github')));
    await tester.pump();
    expect(harness.host.openedUrls, <String>[kKesongGitHubUrl]);
    await tester.tap(find.byKey(const ValueKey<String>('open-source-gitee')));
    await tester.pump();
    expect(harness.host.openedUrls, <String>[
      kKesongGitHubUrl,
      kKesongGiteeUrl,
    ]);
  });

  testWidgets('开源主页链接打不开时提示并可复制链接兜底，窄屏不溢出', (tester) async {
    await _setSurface(tester);
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    harness.host.openUrlResult = false;
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText =
              (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.pumpWidget(
      _wrap(
        harness.container,
        const OpenSourcePage(),
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('open-source-github')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(harness.host.openedUrls, <String>[kKesongGitHubUrl]);
    expect(find.text('没能打开 GitHub，可复制链接到浏览器访问'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
    await tester.tap(find.text('复制链接'));
    await tester.pump();
    expect(copiedText, kKesongGitHubUrl);
    expect(tester.takeException(), isNull);
  });

  testWidgets('QQ 群链接打不开时提示并可复制群号兜底', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    harness.host.openUrlResult = false;
    await harness.manager.bootstrap();
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText =
              (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    final router = GoRouter(
      initialLocation: '/settings',
      routes: <RouteBase>[
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsPage(),
        ),
      ],
    );
    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        router,
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final row = find.byKey(const ValueKey<String>('settings-qq-group-row'));
    await _scrollTo(tester, row);
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(harness.host.openedUrls, <String>[kKesongQqGroupUrl]);
    expect(find.text('没能拉起 QQ，可复制群号到 QQ 里搜索加入'), findsOneWidget);
    expect(find.text('复制群号'), findsOneWidget);

    await tester.tap(find.text('复制群号'));
    await tester.pump();
    expect(copiedText, '1138822027');
  });

  testWidgets('设置页关于卡：官网入口打开官网', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    final router = GoRouter(
      initialLocation: '/settings',
      routes: <RouteBase>[
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsPage(),
        ),
      ],
    );
    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        router,
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final row = find.byKey(const ValueKey<String>('settings-website-row'));
    await _scrollTo(tester, row);
    expect(find.text('版本'), findsNothing);
    expect(find.text('官网'), findsOneWidget);
    expect(find.text('ydgg123.cv · 下载与更新说明'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('关于')).dy,
      lessThan(tester.getTopLeft(find.text('官网')).dy),
    );
    expect(
      tester.getTopLeft(find.text('官网')).dy,
      lessThan(tester.getTopLeft(find.text('加入 QQ 群')).dy),
    );

    await tester.tap(row);
    await tester.pump();
    expect(harness.host.openedUrls, <String>[kKesongWebsiteUrl]);
    expect(find.text('没能打开官网，可复制链接到浏览器访问'), findsNothing);
  });

  testWidgets('官网链接打不开时提示并可复制链接兜底', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    harness.host.openUrlResult = false;
    await harness.manager.bootstrap();
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText =
              (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    final router = GoRouter(
      initialLocation: '/settings',
      routes: <RouteBase>[
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsPage(),
        ),
      ],
    );
    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        router,
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final row = find.byKey(const ValueKey<String>('settings-website-row'));
    await _scrollTo(tester, row);
    await tester.tap(row);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(harness.host.openedUrls, <String>[kKesongWebsiteUrl]);
    expect(find.text('没能打开官网，可复制链接到浏览器访问'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
    await tester.tap(find.text('复制链接'));
    await tester.pump();
    expect(copiedText, kKesongWebsiteUrl);
  });

  testWidgets('更新确认（简化）：权限无新增时展示版本变化，确认后更新并保留数据', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.installAndEnable();
    await harness.fs.writeBytes(
      '/mem/kesong-plugin-data/$_pluginId/state.txt',
      utf8.encode('keep-me'),
    );
    final nextBytes = Uint8List.fromList(
      packTestPlugin(
        samplePluginFiles(manifest: sampleManifestMap(version: '1.0.1')),
      ),
    );
    harness.fileBytes = nextBytes;
    harness.host.nextFile = const PickedPluginFile(
      path: '/tmp/hello-music-1.0.1.mplugin',
      name: 'hello-music-1.0.1.mplugin',
      size: 2797,
    );

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    final installButton = find.byKey(
      const ValueKey<String>('plugins-install-from-file'),
    );
    await _scrollTo(tester, installButton);
    await tester.tap(installButton);
    await _waitFor(tester, find.text('新版本 1.0.1，权限无变化'));

    expect(find.text('更新插件 · 权限无变化'), findsOneWidget);
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('v1.0.0 → v1.0.1'), findsOneWidget);
    expect(find.text('将替换已安装的 v1.0.0，插件数据与登录状态会保留。'), findsOneWidget);
    expect(find.text('权限变化（v1.0.0 → v1.0.1）'), findsNothing);
    expect(find.text('更新'), findsOneWidget);
    expect(find.text('更新并启用'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('plugin-install-confirm')),
    );
    await _waitFor(tester, find.text('已更新并启用「iTunes 试听」'));
    await tester.pumpAndSettle();

    final entry = harness.state.entry(_pluginId)!;
    expect(entry.record.version, '1.0.1');
    expect(entry.record.enabled, isTrue);
    expect(entry.status, PluginStatus.running);
    expect(
      utf8.decode(
        harness.fs.files['/mem/kesong-plugin-data/$_pluginId/state.txt']!,
      ),
      'keep-me',
    );
  });

  testWidgets('更新确认（完整）：新增权限/域名/槽位时列出变化并要求完整确认', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.installAndEnable();
    final nextManifest = sampleManifestMap(
      version: '1.0.1',
      permissions: const <String>['net', 'storage', 'secrets'],
      secrets: const <String>['token'],
      hosts: const <String>[
        'itunes.apple.com',
        '*.apple.com',
        'api.example.com',
      ],
    );
    harness.fileBytes = Uint8List.fromList(
      packTestPlugin(samplePluginFiles(manifest: nextManifest)),
    );
    harness.host.nextFile = const PickedPluginFile(
      path: '/tmp/hello-music-1.0.1.mplugin',
      name: 'hello-music-1.0.1.mplugin',
      size: 2797,
    );

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    final installButton = find.byKey(
      const ValueKey<String>('plugins-install-from-file'),
    );
    await _scrollTo(tester, installButton);
    await tester.tap(installButton);
    await _waitFor(tester, find.text('权限变化（v1.0.0 → v1.0.1）'));

    expect(find.text('更新插件 · 请确认新的权限'), findsOneWidget);
    expect(find.text('新增权限'), findsOneWidget);
    expect(find.text('安全存储'), findsWidgets);
    expect(find.text('新增域名'), findsOneWidget);
    expect(find.text('api.example.com'), findsWidgets);
    expect(find.text('新增槽位'), findsOneWidget);
    expect(find.text('token'), findsWidgets);
    expect(find.text('新版本 1.0.1，权限无变化'), findsNothing);
    final confirm = find.byKey(
      const ValueKey<String>('plugin-install-confirm'),
    );
    await _scrollTo(tester, confirm, delta: 160);
    await tester.tap(confirm);
    await _waitFor(tester, find.text('已更新并启用「iTunes 试听」'));
    await tester.pumpAndSettle();

    final record = harness.state.entry(_pluginId)!.record;
    expect(record.version, '1.0.1');
    expect(record.approved.permissions, contains('secrets'));
    expect(record.approved.secrets, contains('token'));
    expect(record.approved.hosts, contains('api.example.com'));
  });

  testWidgets('网址安装：输入地址→下载→确认弹层显示网址来源→安装并清理临时文件', (tester) async {
    await _setSurface(tester);
    final packageBytes = packTestPlugin(samplePluginFiles());
    final downloader = _FakePackageDownloader();
    const url = 'https://example.com/hello-music-1.0.0.mplugin';
    downloader.byUrl[url] = packageBytes;
    final harness = _UiHarness(
      extraOverrides: [
        pluginPackageDownloaderProvider.overrideWithValue(downloader),
      ],
    );
    addTearDown(harness.dispose);
    harness.fileBytes = packageBytes;
    await harness.manager.bootstrap();

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    // 安装区默认折叠：先展开「从网址安装」。
    expect(
      find.byKey(const ValueKey<String>('plugins-url-input')),
      findsNothing,
    );
    final urlToggle = find.byKey(const ValueKey<String>('plugins-url-toggle'));
    await _scrollTo(tester, urlToggle);
    await tester.tap(urlToggle);
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey<String>('plugins-url-input'));
    await _scrollTo(tester, input);
    await tester.enterText(input, url);
    final button = find.byKey(const ValueKey<String>('plugins-url-install'));
    await _scrollTo(tester, button);
    await tester.tap(button);
    await _waitFor(tester, find.text('安装并启用'));

    expect(find.text('来源：网址安装'), findsOneWidget);
    expect(find.text('安装插件'), findsOneWidget);
    final confirm = find.byKey(
      const ValueKey<String>('plugin-install-confirm'),
    );
    await _scrollTo(tester, confirm, delta: 160);
    await tester.tap(confirm);
    await _waitFor(tester, find.text('已安装并启用「iTunes 试听」'));
    await tester.pumpAndSettle();

    final record = harness.state.entry(_pluginId)!.record;
    expect(record.version, '1.0.0');
    expect(record.origin.type, 'url');
    expect(record.origin.url, url);
    expect(downloader.calls, 1);
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);
    expect(await tester.runAsync(() => downloader.lastFile!.exists()), isFalse);
  });

  testWidgets('网址安装：空地址与 HTTP 地址给出错误提示且不下载', (tester) async {
    await _setSurface(tester);
    final downloader = _FakePackageDownloader();
    final harness = _UiHarness(
      extraOverrides: [
        pluginPackageDownloaderProvider.overrideWithValue(downloader),
      ],
    );
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    final urlToggle = find.byKey(const ValueKey<String>('plugins-url-toggle'));
    await _scrollTo(tester, urlToggle);
    await tester.tap(urlToggle);
    await tester.pumpAndSettle();
    final input = find.byKey(const ValueKey<String>('plugins-url-input'));
    final button = find.byKey(const ValueKey<String>('plugins-url-install'));
    await _scrollTo(tester, button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('请输入插件下载地址'), findsOneWidget);

    await tester.enterText(input, 'http://example.com/a.mplugin');
    await _scrollTo(tester, button);
    await tester.tap(button);
    await _waitFor(tester, find.textContaining('仅支持 HTTPS'));
    expect(downloader.calls, 0);
    expect(harness.state.entries, isEmpty);
  });

  testWidgets('插件源：添加后展示名称与条目，从源安装记录来源，移除源不卸载插件', (tester) async {
    await _setSurface(tester);
    final packageBytes = packTestPlugin(samplePluginFiles());
    final packageSha = sha256.convert(packageBytes).toString();
    const sourceUrl = 'https://plugins.example.com/index.json';
    const packageUrl = 'https://plugins.example.com/hello-music-1.0.0.mplugin';
    final sourceJson = jsonEncode(<String, dynamic>{
      'schema': 1,
      'name': '社区源',
      'plugins': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': _pluginId,
          'name': 'iTunes 试听',
          'version': '1.0.0',
          'url': packageUrl,
          'sha256': packageSha,
        },
      ],
    });
    final indexDownloader = _FakeDownloader((uri) async {
      if (uri.toString() == sourceUrl) return sourceJson;
      throw const ArtifactDownloadException('404');
    });
    final packageDownloader = _FakePackageDownloader();
    packageDownloader.byUrl[packageUrl] = packageBytes;
    final harness = _UiHarness(
      extraOverrides: [
        pluginArtifactDownloaderProvider.overrideWithValue(indexDownloader),
        pluginPackageDownloaderProvider.overrideWithValue(packageDownloader),
      ],
    );
    addTearDown(harness.dispose);
    harness.fileBytes = packageBytes;
    await harness.manager.bootstrap();

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('plugin-source-url-input')),
      findsNothing,
    );
    final sourcesToggle = find.byKey(
      const ValueKey<String>('plugins-sources-toggle'),
    );
    await _scrollTo(tester, sourcesToggle);
    await tester.tap(sourcesToggle);
    await tester.pumpAndSettle();
    final sourceInput = find.byKey(
      const ValueKey<String>('plugin-source-url-input'),
    );
    await _scrollTo(tester, sourceInput);
    await tester.enterText(sourceInput, sourceUrl);
    final addButton = find.byKey(const ValueKey<String>('plugin-source-add'));
    await _scrollTo(tester, addButton);
    await tester.tap(addButton);
    await _waitFor(tester, find.text('社区源'));

    expect(find.textContaining('v1.0.0 · hello-music'), findsOneWidget);
    expect(find.text('iTunes 试听'), findsOneWidget);
    final sourceInstall = find.byKey(
      const ValueKey<String>('plugin-source-install-hello-music'),
    );
    await _scrollTo(tester, sourceInstall);
    await tester.tap(sourceInstall);
    await _waitFor(tester, find.text('安装并启用'));
    expect(find.text('来源：插件源'), findsOneWidget);
    final confirm = find.byKey(
      const ValueKey<String>('plugin-install-confirm'),
    );
    await tester.ensureVisible(confirm);
    await tester.pump();
    await tester.tap(confirm);
    await _waitFor(tester, find.text('已安装并启用「iTunes 试听」'));
    await tester.pumpAndSettle();

    final record = harness.state.entry(_pluginId)!.record;
    expect(record.origin.type, 'source');
    expect(record.origin.url, packageUrl);
    expect(record.origin.sourceUrl, sourceUrl);
    expect(
      await tester.runAsync(() => packageDownloader.lastFile!.exists()),
      isFalse,
    );
    expect(find.text('已安装 v1.0.0'), findsOneWidget);

    final removeButton = find.byKey(
      const ValueKey<String>('plugin-source-remove-$sourceUrl'),
    );
    await _scrollTo(tester, removeButton);
    await tester.tap(removeButton);
    await tester.pumpAndSettle();
    expect(find.text('移除这个插件源？'), findsOneWidget);
    expect(find.textContaining('不会卸载已安装的插件'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '移除'));
    await _waitFor(tester, find.text('还没有添加插件源。'));

    expect(harness.state.entry(_pluginId), isNotNull);
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);
    expect(harness.state.entry(_pluginId)?.record.enabled, isTrue);
  });

  testWidgets('详情页 updateURL：发现新版本→下载→简化确认更新→卡片回到已是最新', (tester) async {
    await _setSurface(tester);
    const updateJsonUrl = 'https://example.com/hello-music/update.json';
    const packageUrl = 'https://example.com/hello-music-1.0.1.mplugin';
    final nextBytes = Uint8List.fromList(
      packTestPlugin(
        samplePluginFiles(manifest: sampleManifestMap(version: '1.0.1')),
      ),
    );
    final nextSha = sha256.convert(nextBytes).toString();
    final indexDownloader = _FakeDownloader((uri) async {
      if (uri.toString() == updateJsonUrl) {
        return jsonEncode(<String, dynamic>{
          'version': '1.0.1',
          'url': packageUrl,
          'sha256': nextSha,
        });
      }
      throw const ArtifactDownloadException('404');
    });
    final packageDownloader = _FakePackageDownloader();
    packageDownloader.byUrl[packageUrl] = nextBytes;
    final harness = _UiHarness(
      extraOverrides: [
        pluginArtifactDownloaderProvider.overrideWithValue(indexDownloader),
        pluginPackageDownloaderProvider.overrideWithValue(packageDownloader),
      ],
    );
    addTearDown(harness.dispose);
    harness.fileBytes = nextBytes;
    await harness.manager.bootstrap();
    final manifestV1 = sampleManifestMap(version: '1.0.0')
      ..['updateURL'] = updateJsonUrl;
    final staged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles(manifest: manifestV1)),
    );
    final record = await harness.manager.installStaged(staged);
    await harness.manager.enablePlugin(record.id);

    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        _pluginRouter(initial: '/plugins/$_pluginId'),
        theme: _theme(KesongThemeStyle.cream, Brightness.light),
      ),
    );
    await tester.pump();
    await _waitFor(tester, find.text('发现新版本 v1.0.1（当前 v1.0.0）'));
    expect(find.text('插件更新'), findsOneWidget);
    final updateButton = find.byKey(
      const ValueKey<String>('plugin-detail-update'),
    );
    await _scrollTo(tester, updateButton);
    await tester.tap(updateButton);
    await _waitFor(tester, find.text('新版本 1.0.1，权限无变化'));
    expect(find.text('更新插件 · 权限无变化'), findsOneWidget);
    final confirm = find.byKey(
      const ValueKey<String>('plugin-install-confirm'),
    );
    await tester.ensureVisible(confirm);
    await tester.pump();
    await tester.tap(confirm);
    await _waitFor(tester, find.text('已更新并启用「iTunes 试听」'));
    await tester.pumpAndSettle();

    final updated = harness.state.entry(_pluginId)!.record;
    expect(updated.version, '1.0.1');
    expect(updated.origin.type, 'url');
    expect(updated.origin.url, packageUrl);
    expect(harness.state.entry(_pluginId)?.status, PluginStatus.running);
    await _waitFor(tester, find.text('已是最新版本 v1.0.1'));
  });

  test('音效数据插件角色标签与分组归属（含混合角色）', () {
    final pure = PluginManifest.parse(_effectsManifestMap());
    expect(pure.isPureEffectsDataPlugin, isTrue);
    expect(pluginRoleLabel(pure), '音效数据插件');
    expect(pluginInEffectsDataGroup(pure), isTrue);
    expect(pluginInAccountGroup(pure), isFalse);
    expect(pluginRoleIcon(pure), Icons.graphic_eq_rounded);
    final mixed = PluginManifest.parse(<String, dynamic>{
      ...sampleManifestMap(id: 'mixed-effects'),
      'name': '混合插件',
      'capabilities': <String>['playback.effects@1'],
      'effects': <String, dynamic>{'data': 'effects.json'},
    });
    expect(mixed.isPureEffectsDataPlugin, isFalse);
    expect(pluginRoleLabel(mixed), '音源插件 · 音效数据');
    expect(pluginInEffectsDataGroup(mixed), isFalse);
    expect(pluginInAccountGroup(mixed), isFalse);
    expect(pluginCapabilityLabel('playback.effects@1'), '音效数据');
  });

  testWidgets('插件页分组：音效数据插件独立成组、不串组且可折叠持久化', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final effectsStaged = await harness.manager.stageFromBytes(
      packTestPlugin(_effectsPluginFiles()),
    );
    final effectsRecord = await harness.manager.installStaged(effectsStaged);
    await harness.manager.enablePlugin(effectsRecord.id);
    final sourceStaged = await harness.manager.stageFromBytes(
      packTestPlugin(samplePluginFiles()),
    );
    final sourceRecord = await harness.manager.installStaged(sourceStaged);
    await harness.manager.enablePlugin(sourceRecord.id);
    expect(harness.state.effectsData['autoeq-demo']?.presetCount, 3);

    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('plugins-section-effects')),
    );
    final effectsSection = find.byKey(
      const ValueKey<String>('plugins-section-effects'),
    );
    expect(effectsSection, findsOneWidget);
    expect(
      find.descendant(of: effectsSection, matching: find.text('音效数据')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: effectsSection,
        matching: find.text('只补充耳机校正与预设包，不登录、不负责任何音源'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: effectsSection, matching: find.text('AutoEq 扩展数据')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: effectsSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: effectsSection, matching: find.text('iTunes 试听')),
      findsNothing,
    );
    final sourceSection = find.byKey(
      const ValueKey<String>('plugins-section-source'),
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('AutoEq 扩展数据')),
      findsNothing,
    );
    expect(
      find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
      findsOneWidget,
    );

    // 折叠后条目隐藏、标题保留，并写入分组折叠持久化。
    final toggle = find.byKey(
      const ValueKey<String>('plugins-group-toggle-effects'),
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: effectsSection, matching: find.text('AutoEq 扩展数据')),
      findsNothing,
    );
    expect(
      find.descendant(of: effectsSection, matching: find.text('运行中 1/1')),
      findsOneWidget,
    );
    final saved = jsonDecode(
      harness.kv.values['kesong.plugins.group_expansion.v1']!,
    ) as Map<String, dynamic>;
    expect(saved['effects'], isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: effectsSection, matching: find.text('AutoEq 扩展数据')),
      findsOneWidget,
    );
  });

  testWidgets('插件页分组：仅普通插件时不显示音效数据分组', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.installAndEnable();
    await tester.pumpWidget(_wrap(harness.container, const PluginsPage()));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('plugins-section-effects')),
      findsNothing,
    );
  });

  testWidgets('插件详情：音效数据卡展示能力标签与统计，停用后显示启用提示', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final staged = await harness.manager.stageFromBytes(
      packTestPlugin(_effectsPluginFiles()),
    );
    final record = await harness.manager.installStaged(staged);
    await harness.manager.enablePlugin(record.id);

    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        _pluginRouter(initial: '/plugins/autoeq-demo'),
      ),
    );
    await tester.pump();
    await _waitFor(tester, find.text('AutoEq 扩展数据'));
    expect(find.text('音效数据 · playback.effects@1'), findsOneWidget);
    final card = find.byKey(
      const ValueKey<String>('plugin-detail-effects-data-card'),
    );
    await _scrollTo(tester, card);
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('playback.effects@1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('音效数据插件')),
      findsWidgets,
    );
    expect(
      find.descendant(of: card, matching: find.text('只读数据')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('1 款耳机校正')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('2 个预设包')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('3 个预设')),
      findsOneWidget,
    );

    await harness.manager.disablePlugin('autoeq-demo');
    await tester.pumpAndSettle();
    expect(find.text('1 款耳机校正'), findsNothing);
    expect(find.text('启用后加载音效数据。'), findsOneWidget);
  });

  testWidgets('插件详情：音效数据损坏时展示失败提示而非统计', (tester) async {
    await _setSurface(tester);
    final harness = _UiHarness();
    addTearDown(harness.dispose);
    await harness.manager.bootstrap();
    final staged = await harness.manager.stageFromBytes(
      packTestPlugin(
        _effectsPluginFiles(
          manifest: _effectsManifestMap(id: 'autoeq-broken', name: '损坏音效数据'),
          rawData: '{bad-json',
        ),
      ),
    );
    final record = await harness.manager.installStaged(staged);
    await harness.manager.enablePlugin(record.id);
    expect(harness.state.entry('autoeq-broken')?.status, PluginStatus.error);

    await tester.pumpWidget(
      _wrapRouter(
        harness.container,
        _pluginRouter(initial: '/plugins/autoeq-broken'),
      ),
    );
    await tester.pump();
    await _waitFor(tester, find.text('损坏音效数据'));
    final card = find.byKey(
      const ValueKey<String>('plugin-detail-effects-data-card'),
    );
    await _scrollTo(tester, card);
    expect(
      find.descendant(
        of: card,
        matching: find.text('音效数据加载失败，暂时不会出现在音效页；修正插件或重新启用后重试。'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.textContaining('款耳机校正')),
      findsNothing,
    );
  });
}
