import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show ByteData, MethodChannel, StandardMethodCodec;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/artifacts/artifact_downloader.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/capabilities/plugin_source_adapter.dart';
import 'package:kesong/features/plugins/lx/lx_script_meta.dart';
import 'package:kesong/features/plugins/manager/plugin_channel_config.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart';
import 'package:kesong/features/plugins/manager/plugin_storage_fs.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';
import 'package:kesong/features/plugins/ui/lx_import_sheet.dart';
import 'package:kesong/features/plugins/ui/plugin_detail_page.dart';
import 'package:kesong/features/plugins/ui/plugin_widgets.dart';
import 'package:kesong/features/plugins/ui/plugins_page.dart';
import 'package:material_ui/material_ui.dart';

import 'support/plugin_test_support.dart' hide MemoryKeyValueStore;

const String _lxName = '测试音源';
const String _lxAuthor = '某作者';
const String _lxCode = r'''
/**
 * @name 测试音源
 * @author 某作者
 * @description 测试用洛雪脚本
 * @version 1.0.0
 */
lx.on(lx.EVENT_NAMES.request, async () => ({ url: 'https://example.com/a.mp3' }));
''';

String _probeJson({bool withWy = true}) {
  return jsonEncode(<String, Object?>{
    'inited': <String, Object?>{
      'status': true,
      'sources': <String, Object?>{
        'tx': <String, Object?>{
          'name': 'QQ音乐',
          'type': 'music',
          'actions': <String>['musicUrl'],
          'qualitys': <String>['128k', '320k'],
        },
        if (withWy)
          'wy': <String, Object?>{
            'name': '网易云音乐',
            'type': 'music',
            'actions': <String>['musicUrl'],
            'qualitys': <String>['128k'],
          },
      },
    },
  });
}

class _FakeHost extends KesongPluginHost {
  _FakeHost() : super(channel: const MethodChannel('kesong.lx.test/noop'));

  PickedPluginFile? nextLxFile;
  bool openUrlResult = true;

  @override
  Future<PickedPluginFile?> pickLxScriptFile() async => nextLxFile;

  @override
  Future<bool> openUrl(String url) async => openUrlResult;
}

class _FakeDownloader extends ArtifactDownloader {
  _FakeDownloader();

  String code = _lxCode;
  Object? error;

  @override
  Future<String> fetchText(
    Uri uri, {
    Duration timeout = const Duration(seconds: 12),
    int maxBytes = 2 * 1024 * 1024,
    bool Function(Uri uri)? allowUri,
  }) async {
    if (error != null) throw error!;
    return code;
  }
}

class _LxHarness {
  _LxHarness({String probePayload = ''})
    : probeJson = probePayload.isEmpty ? _probeJson() : probePayload {
    final kv = MemoryKeyValueStore();
    kv.values['kesong.plugins.group_expansion.v1'] = jsonEncode(
      <String, dynamic>{'account': true, 'source': true},
    );
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        pluginStorageFsProvider.overrideWithValue(MemoryPluginStorageFs()),
        pluginHostProvider.overrideWithValue(host),
        pluginSecretsStoreProvider.overrideWithValue(MemoryPluginSecrets()),
        pluginFileReaderProvider.overrideWithValue(
          (path) async => Uint8List.fromList(utf8.encode(fileCode)),
        ),
        pluginArtifactDownloaderProvider.overrideWithValue(downloader),
        pluginDeviceInfoProvider.overrideWithValue(
          const PluginDeviceInfo(
            platform: 'android',
            osVersion: '15',
            language: 'zh-Hans',
            appVersion: '1.0.7',
          ),
        ),
        pluginRuntimeFactoryProvider.overrideWithValue(
          () => FakePluginRuntime(
            activationByPluginId: (id) {
              if (id == 'lx-probe') {
                return PluginActivation(
                  sources: <RegisteredSource>[
                    RegisteredSource(
                      id: 'lx-probe',
                      capabilities: <String, RegisteredCapability>{
                        'playback.audio@1': RegisteredCapability(
                          methods: const <String>{},
                          constants: <String, Object?>{'probe': probeJson},
                        ),
                      },
                    ),
                  ],
                );
              }
              return PluginActivation(
                sources: <RegisteredSource>[
                  RegisteredSource(
                    id: lxSourceIdFor(id),
                    capabilities: <String, RegisteredCapability>{
                      'playback.audio@1': const RegisteredCapability(
                        methods: <String>{'getAudioSource'},
                        constants: <String, Object?>{
                          'foreignSongs': true,
                          'foreignSources': <String>['qq', 'netease'],
                          'qualities': <String>['standard', 'high', 'lossless'],
                        },
                      ),
                    },
                  ),
                ],
              );
            },
          ),
        ),
        defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
      ],
    );
  }

  final String probeJson;
  final _FakeHost host = _FakeHost();
  final _FakeDownloader downloader = _FakeDownloader();
  String fileCode = _lxCode;
  late final ProviderContainer container;

  PluginManagerNotifier get manager =>
      container.read(pluginManagerProvider.notifier);

  PluginManagerState get state => container.read(pluginManagerProvider);
}

GoRouter _router({String initial = '/plugins'}) {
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

Future<void> _setSurface(
  WidgetTester tester, {
  Size size = const Size(412, 915),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    220,
    scrollable: find.byType(Scrollable).first,
    maxScrolls: 60,
  );
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openLxImport(WidgetTester tester, _LxHarness harness) async {
  await harness.manager.bootstrap();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: harness.container,
      child: MaterialApp.router(
        theme: kesongThemeFor(KesongThemeStyle.cream, Brightness.light),
        routerConfig: _router(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final entry = find.byKey(const ValueKey<String>('plugins-import-lx'));
  await _scrollTo(tester, entry);
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('插件页有洛雪导入入口：粘贴脚本检测后可编辑名称并导入启用', (tester) async {
    await _setSurface(tester);
    final harness = _LxHarness();
    addTearDown(harness.container.dispose);
    await _openLxImport(tester, harness);

    expect(find.text('导入洛雪音源'), findsWidgets);
    await tester.enterText(
      find.byKey(const ValueKey<String>('lx-import-code-field')),
      _lxCode,
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-code-submit')),
    );

    expect(
      find.byKey(const ValueKey<String>('lx-import-name-field')),
      findsOneWidget,
    );
    expect(find.text('洛雪兼容'), findsOneWidget);
    expect(find.text('未验证第三方脚本'), findsOneWidget);
    // 支持的 QQ 音乐与不支持的网易云音乐都在确认信息中出现。
    expect(find.textContaining('QQ音乐'), findsWidgets);
    expect(find.textContaining('网易云音乐'), findsWidgets);

    final nameField = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('lx-import-name-field')),
    );
    expect(nameField.controller?.text, _lxName);
    await tester.enterText(
      find.byKey(const ValueKey<String>('lx-import-name-field')),
      '自定义洛雪',
    );
    await tester.pump();

    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-confirm')),
    );

    expect(find.textContaining('已导入并启用「自定义洛雪」'), findsOneWidget);
    final id = lxPluginIdForName('自定义洛雪');
    final record = harness.state.entry(id)?.record;
    expect(record, isNotNull);
    expect(record!.lxAllowHttp, isTrue);
    expect(record.enabled, isTrue);
    expect(harness.state.entry(id)?.manifest?.isLxScript, isTrue);
    expect(pluginRoleLabel(harness.state.entry(id)?.manifest), '洛雪兼容脚本');
  });

  testWidgets('从 .js 文件导入：读取后自动进入确认态并带入文件名兜底', (tester) async {
    await _setSurface(tester);
    final harness = _LxHarness();
    addTearDown(harness.container.dispose);
    harness.host.nextLxFile = const PickedPluginFile(
      path: '/mem/linux.do.js',
      name: 'linux.do.js',
      size: 123,
    );
    // 没有 @name 头注释时用文件名兜底。
    harness.fileCode = "lx.send(lx.EVENT_NAMES.inited, { status: true, sources: { tx: { type: 'music', actions: ['musicUrl'], qualitys: ['128k'] } } });";
    await _openLxImport(tester, harness);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-pick-file')),
    );

    expect(
      find.byKey(const ValueKey<String>('lx-import-name-field')),
      findsOneWidget,
    );
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('lx-import-name-field')),
    );
    expect(field.controller?.text, 'linux.do');
  });

  testWidgets('HTTPS 链接读取脚本；非法链接与下载失败给出明确提示', (tester) async {
    await _setSurface(tester);
    final harness = _LxHarness();
    addTearDown(harness.container.dispose);
    await _openLxImport(tester, harness);

    await tester.enterText(
      find.byKey(const ValueKey<String>('lx-import-url-field')),
      'http://example.com/source.js',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-url-submit')),
    );
    expect(find.text('请输入 https:// 开头的洛雪脚本链接'), findsOneWidget);

    harness.downloader.error = Exception('网络断开');
    await tester.enterText(
      find.byKey(const ValueKey<String>('lx-import-url-field')),
      'https://example.com/source.js',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-url-submit')),
    );
    expect(find.textContaining('下载脚本失败'), findsOneWidget);

    harness.downloader.error = null;
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-url-submit')),
    );
    expect(
      find.byKey(const ValueKey<String>('lx-import-name-field')),
      findsOneWidget,
    );
    expect(find.textContaining('QQ音乐'), findsWidgets);
  });

  testWidgets('探测失败（初始化失败 / 不支持平台 / 空内容）在弹层显示原因', (tester) async {
    await _setSurface(tester);
    final harness = _LxHarness(
      probePayload: jsonEncode(<String, Object?>{
        'inited': <String, Object?>{'status': false, 'message': '接口已失效'},
      }),
    );
    addTearDown(harness.container.dispose);
    await _openLxImport(tester, harness);

    await tester.enterText(
      find.byKey(const ValueKey<String>('lx-import-code-field')),
      _lxCode,
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-code-submit')),
    );
    expect(find.text('脚本初始化失败：接口已失效'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('lx-import-code-field')),
      '   ',
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-code-submit')),
    );
    expect(find.text('请先粘贴洛雪脚本代码'), findsOneWidget);
  });

  testWidgets('列表与详情：展示洛雪标识、HTTP 开关默认开启并可关闭、支持重新导入', (tester) async {
    await _setSurface(tester);
    final harness = _LxHarness();
    addTearDown(harness.container.dispose);
    await harness.manager.bootstrap();
    final probe = LxScriptProbeResult(
      meta: const LxScriptMeta(
        name: _lxName,
        author: _lxAuthor,
        description: '测试用洛雪脚本',
        version: '1.0.0',
      ),
      platforms: const <LxPlatformSource>[
        LxPlatformSource(
          platform: 'tx',
          displayName: 'QQ音乐',
          qualities: <String>['128k', '320k'],
        ),
        LxPlatformSource(
          platform: 'wy',
          displayName: '网易云音乐',
          qualities: <String>['128k'],
        ),
      ],
      allPlatformNames: const <String>['QQ音乐', '网易云音乐'],
    );
    final record = await harness.manager.importLxScript(
      code: _lxCode,
      name: _lxName,
      probeResult: probe,
    );
    expect(record.lxAllowHttp, isTrue);

    final router = _router();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: harness.container,
        child: MaterialApp.router(
          theme: kesongThemeFor(KesongThemeStyle.cream, Brightness.light),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(_lxName), findsOneWidget);
    expect(find.text('洛雪兼容'), findsWidgets);
    expect(find.text('第三方脚本'), findsWidgets);
    // 洛雪脚本走音源分组，不进入账号分组。
    expect(
      pluginInAccountGroup(harness.state.entry(record.id)!.manifest),
      isFalse,
    );

    await tester.tap(find.text(_lxName));
    await tester.pumpAndSettle();
    expect(find.byType(PluginDetailPage), findsOneWidget);
    expect(find.text('洛雪兼容脚本'), findsWidgets);
    expect(find.text('允许 HTTP 明文请求'), findsOneWidget);
    final switchFinder = find.byKey(
      const ValueKey<String>('plugin-lx-http-switch'),
    );
    await _scrollTo(tester, switchFinder);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);
    await _tapVisible(tester, switchFinder);
    expect(harness.state.entry(record.id)?.record.lxAllowHttp, isFalse);
    expect(find.text('已关闭 HTTP 明文请求'), findsOneWidget);

    // 取流优先级：默认普通，可切到优先并即时同步到运行中的解析器。
    expect(find.text('取流优先级'), findsOneWidget);
    final priorityChip = find.byKey(
      const ValueKey<String>('plugin-lx-priority-1'),
    );
    await _scrollTo(tester, priorityChip);
    await _tapVisible(tester, priorityChip);
    expect(harness.state.entry(record.id)?.record.lxPriority, 1);
    expect(find.text('已设为优先优先级'), findsOneWidget);
    expect(harness.state.entry(record.id)!.manifest!.sources, hasLength(1));
    expect(
      harness.state.entry(record.id)!.manifest!.sources.single.id,
      record.id,
    );
    final resolvers = harness.container
        .read(pluginCommunityResolversProvider)
        .whereType<PluginCommunityResolver>()
        .where((resolver) => resolver.pluginId == record.id)
        .toList();
    expect(resolvers, hasLength(1));
    expect(resolvers.single.name, _lxName);
    expect(resolvers.single.priority, 1);
    expect(
      resolvers.single.supports.map((source) => source.id).toSet(),
      <String>{'qq', 'netease'},
    );

    // 权限与域名卡片不把 hosts:['*'] 渲染成「全部域名」警告。
    await _scrollTo(
      tester,
      find.text('洛雪兼容通道只允许访问公网地址，会拦截内网与本地地址；不携带可颂音乐 Cookie 或登录凭证，只转发脚本自己的请求头。'),
    );
    expect(find.text('全部域名'), findsNothing);

    // 重新导入：弹出同一个洛雪导入弹层，更新后保留已关闭 HTTP 的偏好。
    final reimport = find.byKey(const ValueKey<String>('plugin-lx-reimport'));
    await _tapVisible(tester, reimport);
    expect(find.byType(LxImportSheet), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey<String>('lx-import-code-field')),
      _lxCode,
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-code-submit')),
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-confirm')),
    );
    expect(find.textContaining('已更新并启用'), findsOneWidget);
    expect(harness.state.entry(record.id)?.record.lxAllowHttp, isFalse);
    expect(harness.state.entry(record.id)?.record.lxPriority, 1);
    expect(harness.state.entry(record.id)?.record.version, isNot('1.0.0'));
  });

  testWidgets('原生缺少 pickLxScriptFile 时自动回退到 pickPluginFile；两者都缺才报不支持', (
    tester,
  ) async {
    const channel = MethodChannel('kesong.lx.test/picker');
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    var fallbackAvailable = true;
    messenger.setMockMessageHandler(channel.name, (ByteData? message) async {
      final call = const StandardMethodCodec().decodeMethodCall(message!);
      calls.add(call.method);
      if (call.method == 'pickPluginFile' && fallbackAvailable) {
        return const StandardMethodCodec().encodeSuccessEnvelope(
          <String, Object?>{
            'path': '/tmp/yuzhou.js',
            'name': 'yuzhou.js',
            'size': 42,
          },
        );
      }
      return null;
    });
    addTearDown(() => messenger.setMockMessageHandler(channel.name, null));
    final host = KesongPluginHost(channel: channel);
    final file = await host.pickLxScriptFile();
    expect(file?.path, '/tmp/yuzhou.js');
    expect(file?.name, 'yuzhou.js');
    expect(file?.size, 42);
    expect(calls, <String>['pickLxScriptFile', 'pickPluginFile']);

    calls.clear();
    fallbackAvailable = false;
    await expectLater(
      host.pickLxScriptFile(),
      throwsA(
        isA<PluginHostUnavailable>().having(
          (e) => e.message,
          'message',
          '当前设备不支持选择洛雪脚本文件',
        ),
      ),
    );
    expect(calls, <String>['pickLxScriptFile', 'pickPluginFile']);
  });

  testWidgets('窄屏 320 宽：导入弹层与详情页不溢出', (tester) async {
    await _setSurface(tester, size: const Size(320, 568));
    final harness = _LxHarness();
    addTearDown(harness.container.dispose);
    await _openLxImport(tester, harness);

    await tester.enterText(
      find.byKey(const ValueKey<String>('lx-import-code-field')),
      _lxCode,
    );
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-code-submit')),
    );
    expect(tester.takeException(), isNull);
    await _tapVisible(
      tester,
      find.byKey(const ValueKey<String>('lx-import-confirm')),
    );
    expect(tester.takeException(), isNull);

    final id = lxPluginIdForName(_lxName);
    await tester.tap(find.text(_lxName));
    await tester.pumpAndSettle();
    expect(find.byType(PluginDetailPage), findsOneWidget);
    expect(harness.state.entry(id)?.record.enabled, isTrue);
    expect(tester.takeException(), isNull);
  });

  group('插件页洛雪音源独立分组与添加入口位置（M79）', () {
    Future<LxScriptProbeResult> probeOf(String name) async =>
        LxScriptProbeResult(
          meta: LxScriptMeta(
            name: name,
            author: _lxAuthor,
            description: '测试',
            version: '1.0.0',
          ),
          platforms: const <LxPlatformSource>[
            LxPlatformSource(
              platform: 'tx',
              displayName: 'QQ音乐',
              qualities: <String>['128k', '320k'],
            ),
            LxPlatformSource(
              platform: 'wy',
              displayName: '网易云音乐',
              qualities: <String>['128k'],
            ),
          ],
          allPlatformNames: const <String>['QQ音乐', '网易云音乐'],
        );

    Future<void> pumpPlugins(WidgetTester tester, _LxHarness harness) async {
      await harness.manager.bootstrap();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: harness.container,
          child: MaterialApp.router(
            theme: kesongThemeFor(KesongThemeStyle.cream, Brightness.light),
            routerConfig: _router(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('未添加洛雪脚本时洛雪分组完全不显示，添加入口上移独立且不在安装卡片内', (tester) async {
      await _setSurface(tester);
      final harness = _LxHarness();
      addTearDown(harness.container.dispose);
      await harness.manager.bootstrap();
      // 只装普通 .mplugin 音源插件，不装洛雪脚本。
      final staged = await harness.manager.stageFromBytes(
        packTestPlugin(samplePluginFiles()),
      );
      final normalRec = await harness.manager.installStaged(staged);
      await harness.manager.enablePlugin(normalRec.id);

      await pumpPlugins(tester, harness);

      expect(
        find.byKey(const ValueKey<String>('plugins-section-lx')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('plugins-group-toggle-lx')),
        findsNothing,
      );
      expect(find.text('洛雪音源'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('plugins-lx-entry-card')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('plugins-import-lx')),
        findsOneWidget,
      );
      expect(find.text('添加洛雪音源'), findsOneWidget);

      // 位置：入口卡在「音源插件」组标题下方、在「安装与管理」标题上方。
      final sourceHeader = find.byKey(
        const ValueKey<String>('plugins-group-toggle-source'),
      );
      final importCard = find.byKey(
        const ValueKey<String>('plugins-lx-entry-card'),
      );
      await _scrollTo(tester, importCard);
      expect(
        tester.getCenter(importCard).dy > tester.getCenter(sourceHeader).dy,
        isTrue,
      );
      await _scrollTo(tester, find.text('安装与管理'));
      expect(
        tester.getBottomLeft(importCard).dy <=
            tester.getTopLeft(find.text('安装与管理')).dy,
        isTrue,
      );
      // 入口卡内只包含洛雪添加行，不包含从文件安装或插件源行。
      expect(
        find.descendant(of: importCard, matching: find.text('从文件安装')),
        findsNothing,
      );
      expect(
        find.descendant(of: importCard, matching: find.text('插件源')),
        findsNothing,
      );
    });

    testWidgets('导入多个洛雪脚本后单独成组，不混进普通音源插件组', (tester) async {
      await _setSurface(tester);
      final harness = _LxHarness();
      addTearDown(harness.container.dispose);
      await harness.manager.bootstrap();
      final staged = await harness.manager.stageFromBytes(
        packTestPlugin(samplePluginFiles()),
      );
      final normalRec = await harness.manager.installStaged(staged);
      await harness.manager.enablePlugin(normalRec.id);
      await harness.manager.importLxScript(
        code: _lxCode,
        name: '洛雪甲',
        probeResult: await probeOf('洛雪甲'),
      );
      await harness.manager.importLxScript(
        code: _lxCode,
        name: '洛雪乙',
        probeResult: await probeOf('洛雪乙'),
      );

      await pumpPlugins(tester, harness);

      final lxSection = find.byKey(
        const ValueKey<String>('plugins-section-lx'),
      );
      final sourceSection = find.byKey(
        const ValueKey<String>('plugins-section-source'),
      );
      expect(lxSection, findsOneWidget);
      expect(
        find.descendant(of: lxSection, matching: find.text('洛雪甲')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: lxSection, matching: find.text('洛雪乙')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: lxSection, matching: find.text('运行中 2/2')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sourceSection, matching: find.text('洛雪甲')),
        findsNothing,
      );
      expect(
        find.descendant(of: sourceSection, matching: find.text('洛雪乙')),
        findsNothing,
      );
      expect(
        find.descendant(of: lxSection, matching: find.text('iTunes 试听')),
        findsNothing,
      );
      expect(
        find.descendant(of: sourceSection, matching: find.text('iTunes 试听')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('plugins-import-lx')),
        findsOneWidget,
      );
    });

    testWidgets('洛雪分组收起后持久化记住，重建页面仍保持收起', (tester) async {
      await _setSurface(tester);
      final harness = _LxHarness();
      addTearDown(harness.container.dispose);
      final kv = harness.container.read(keyValueStoreProvider) as dynamic;
      await harness.manager.importLxScript(
        code: _lxCode,
        name: '洛雪甲',
        probeResult: await probeOf('洛雪甲'),
      );
      await pumpPlugins(tester, harness);

      final lxToggle = find.byKey(
        const ValueKey<String>('plugins-group-toggle-lx'),
      );
      await _scrollTo(tester, lxToggle);
      await tester.tap(lxToggle);
      await tester.pumpAndSettle();

      final lxSection = find.byKey(
        const ValueKey<String>('plugins-section-lx'),
      );
      expect(lxSection, findsOneWidget);
      expect(
        find.descendant(of: lxSection, matching: find.text('洛雪甲')),
        findsNothing,
      );
      final stored = jsonDecode(
        kv.values['kesong.plugins.group_expansion.v1'] as String,
      ) as Map<String, Object?>;
      expect(stored['lx'], isFalse);

      // 销毁原 State 重建页面验证恢复持久化值。
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await pumpPlugins(tester, harness);

      expect(lxSection, findsOneWidget);
      expect(
        find.descendant(of: lxSection, matching: find.text('洛雪甲')),
        findsNothing,
      );
    });

    testWidgets('旧持久化数据无 lx 字段时兼容读取，洛雪组默认展开可见', (tester) async {
      await _setSurface(tester);
      final harness = _LxHarness();
      addTearDown(harness.container.dispose);
      final kv = harness.container.read(keyValueStoreProvider) as dynamic;
      kv.values['kesong.plugins.group_expansion.v1'] = jsonEncode(
        <String, Object?>{'account': true, 'source': true},
      );
      await harness.manager.importLxScript(
        code: _lxCode,
        name: '洛雪甲',
        probeResult: await probeOf('洛雪甲'),
      );
      await pumpPlugins(tester, harness);

      final lxSection = find.byKey(
        const ValueKey<String>('plugins-section-lx'),
      );
      expect(lxSection, findsOneWidget);
      expect(
        find.descendant(of: lxSection, matching: find.text('洛雪甲')),
        findsOneWidget,
      );
    });

    testWidgets('卸载最后一个洛雪脚本后分组自动隐藏，添加入口仍在', (tester) async {
      await _setSurface(tester);
      final harness = _LxHarness();
      addTearDown(harness.container.dispose);
      final rec = await harness.manager.importLxScript(
        code: _lxCode,
        name: '洛雪甲',
        probeResult: await probeOf('洛雪甲'),
      );
      await pumpPlugins(tester, harness);
      expect(
        find.byKey(const ValueKey<String>('plugins-section-lx')),
        findsOneWidget,
      );

      await harness.manager.uninstallPlugin(rec.id);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('plugins-section-lx')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('plugins-lx-entry-card')),
        findsOneWidget,
      );
    });

    testWidgets('窄屏 320 宽：洛雪分组与独立入口卡不溢出且能点开导入弹层', (tester) async {
      await _setSurface(tester, size: const Size(320, 740));
      final harness = _LxHarness();
      addTearDown(harness.container.dispose);
      const longName = '拾光洛雪第三方超长名称音源脚本测试版';
      await harness.manager.importLxScript(
        code: _lxCode,
        name: longName,
        probeResult: await probeOf(longName),
      );
      await pumpPlugins(tester, harness);

      final lxSection = find.byKey(
        const ValueKey<String>('plugins-section-lx'),
      );
      await _scrollTo(tester, lxSection);
      expect(tester.takeException(), isNull);

      final importEntry = find.byKey(
        const ValueKey<String>('plugins-import-lx'),
      );
      await _scrollTo(tester, importEntry);
      expect(tester.takeException(), isNull);
      await tester.tap(importEntry);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('lx-import-code-field')),
        findsOneWidget,
      );
    });
  });
}
