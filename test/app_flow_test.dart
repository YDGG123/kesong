import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, TargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:go_router/go_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/app.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/app_info.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/core/widgets/kesong_mascot.dart';
import 'package:kesong/core/widgets/kesong_pressable.dart';
import 'package:kesong/core/widgets/kesong_skeleton.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/account/plugin_account_cloud.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/local_music/data/local_music_repository.dart';
import 'package:kesong/features/local_music/local_music_models.dart';
import 'package:kesong/features/local_music/local_music_controller.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/search_playlist.dart';
import 'package:kesong/features/account/recommended_playlists_cache.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cloud_adapter.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/player_page.dart';
import 'package:kesong/features/player/widgets/lyric_stage.dart';
import 'package:kesong/features/player/widgets/mini_player.dart';
import 'package:kesong/features/update/update_bridge.dart';
import 'package:kesong/features/update/update_controller.dart';
import 'package:kesong/features/update/update_manifest.dart';
import 'package:kesong/features/update/update_meta.dart';
import 'package:kesong/features/update/update_network.dart';

import 'image_test_helpers.dart';
import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

class _FakeUpdateNetwork implements UpdateNetwork {
  String manifestText = '';
  Object? fetchError;
  int fetchCalls = 0;

  @override
  Future<String> fetchText(Uri uri) async {
    fetchCalls++;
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
    throw StateError('测试不触发下载');
  }
}

class _FakeUpdateBridge implements UpdateBridge {
  @override
  Future<AppVersion> currentVersion() async =>
      const AppVersion(version: '1.0.0', build: 1);

  @override
  Future<String?> currentAbi() async => 'arm64-v8a';

  @override
  Future<void> shareFile(String path, {String? name}) async {}

  @override
  Future<void> installApk(String path) async {}

  @override
  Future<void> openInstallPermissionSettings() async {}
}

String _updateManifestJson({
  String version = '2.1.0',
  int build = 2,
  String notes = '自动检查更新测试说明',
}) {
  return jsonEncode(<String, Object?>{
    'version': version,
    'build': build,
    'notes': notes,
    'publishedAt': '2026-12-19',
    'ios': <String, Object?>{
      'url': 'https://example.com/kesong-$version-unsigned.ipa',
      'size': 1234,
    },
    'android': <String, Object?>{
      'arm64-v8a': <String, Object?>{
        'url': 'https://example.com/kesong-$version-arm64-v8a.apk',
        'size': 2345,
      },
      'universal': <String, Object?>{
        'url': 'https://example.com/kesong-$version-universal.apk',
        'size': 4567,
      },
    },
  });
}

class _AppHarness {
  _AppHarness()
    : store = MemoryKeyValueStore(),
      engine = FakePlayerEngine(),
      kugou = FakeKugouClient(),
      qq = FakeSourceClient(MusicSource.qq),
      kuwo = FakeSourceClient(MusicSource.kuwo) {
    catalog = buildTestCatalog(kugou: kugou, qq: qq, kuwo: kuwo);
  }

  final MemoryKeyValueStore store;
  final FakePlayerEngine engine;
  final FakeKugouClient kugou;
  final FakeSourceClient qq;
  final FakeSourceClient kuwo;
  late final MusicCatalog catalog;
}

Future<_AppHarness> _pumpApp(
  WidgetTester tester, {
  _AppHarness? harness,
  bool settle = true,
  Future<AppSettings>? initialLoad,
  bool autoUpdateCheck = false,
  _FakeUpdateNetwork? updateNetwork,
  DateTime Function()? updateClock,
  Duration autoCheckDelay = const Duration(milliseconds: 20),
  Duration? autoCheckInterval,
  List<Override> overrides = const <Override>[],
}) async {
  final app = harness ?? _AppHarness();
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    ProviderScope(
      // 测试里关闭 Riverpod 的自动重试，便于稳定断言错误态和手动重试。
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(app.store),
        cacheNativeProvider.overrideWithValue(FakeCacheNative()),
        playerEngineProvider.overrideWithValue(app.engine),
        musicCatalogProvider.overrideWithValue(app.catalog),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
        if (initialLoad != null)
          initialAppSettingsLoadProvider.overrideWithValue(initialLoad),
        updateAutoCheckEnabledProvider.overrideWithValue(autoUpdateCheck),
        if (autoUpdateCheck) ...[
          updateAutoCheckDelayProvider.overrideWithValue(autoCheckDelay),
          updateNetworkProvider.overrideWithValue(
            updateNetwork ?? _FakeUpdateNetwork(),
          ),
          updateBridgeProvider.overrideWithValue(_FakeUpdateBridge()),
          updateManifestUrisProvider.overrideWithValue(<Uri>[
            Uri.parse('https://example.com/update.json'),
          ]),
          if (updateClock != null)
            updateClockProvider.overrideWithValue(updateClock),
          if (autoCheckInterval != null)
            updateAutoCheckIntervalProvider.overrideWithValue(
              autoCheckInterval,
            ),
        ],
        ...overrides,
      ],
      child: const KesongApp(),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }
  return app;
}

Future<void> _openSearch(WidgetTester tester) async {
  await tester.tap(find.byType(TextField));
  await tester.pumpAndSettle();
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.text('我的'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('设置与外观'));
  await tester.pumpAndSettle();
}

class _MutableActiveAccount extends Notifier<ActiveAccount> {
  _MutableActiveAccount(this.initial);

  final ActiveAccount initial;

  @override
  ActiveAccount build() => initial;

  void set(ActiveAccount next) => state = next;
}

ActiveAccount _loggedInRecommendationsAccount(String sourceId) {
  final source = MusicSource.fromId(sourceId);
  return ActiveAccount(
    state: AccountState(
      session: AccountSession(
        token: 'plugin:$sourceId',
        userid: 'u-$sourceId',
        nickname: '${source.label} 用户',
      ),
      ready: true,
      accountLabel: source.label,
    ),
    pluginId: 'official-$sourceId',
    sourceId: sourceId,
    sourceName: source.label,
    shortName: source.id == 'netease' ? '网易云' : source.label,
    supportsDailyVip: false,
  );
}

List<Override> _recommendedOverrides(
  FakeCloudGateway gateway, {
  String sourceId = 'qq',
}) {
  return pluginAccountOverrides(
    loggedIn: true,
    gateway: gateway,
    accountsNotifier: () =>
        FakePluginAccountsNotifier(loggedIn: true, sourceId: sourceId),
    activeAccountOverride: activeAccountProvider.overrideWith((ref) {
      return _loggedInRecommendationsAccount(sourceId);
    }),
  );
}

void main() {
  testWidgets('首页品牌头、搜索框与底部导航齐全', (tester) async {
    await _pumpApp(tester);

    expect(find.text('可颂音乐 · 耳朵的小面包房'), findsOneWidget);
    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('听点什么'), findsOneWidget);
    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('私人 FM'), findsOneWidget);
    expect(find.text('发现'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
    expect(find.byType(MiniPlayer), findsOneWidget);
    // 设置入口只收在「我的」页，发现页右上角不再放齿轮/调节按钮。
    expect(find.byTooltip('设置与外观'), findsNothing);
    // 首页不常驻搜索态才需要的控件。
    expect(find.text('试试搜'), findsNothing);
    expect(find.text('最近搜索'), findsNothing);
    expect(find.text('酷狗'), findsNothing);
    expect(find.text('QQ 音乐'), findsNothing);
    expect(find.text('酷我'), findsNothing);

    // 点搜索框后才出现平台筛选、最近搜索与试试搜，并收起发现内容。
    await _openSearch(tester);
    expect(find.text('酷狗'), findsOneWidget);
    expect(find.text('QQ'), findsOneWidget);
    expect(find.text('酷我'), findsOneWidget);
    expect(find.text('最近搜索'), findsOneWidget);
    expect(find.text('试试搜'), findsOneWidget);
    expect(find.text('听点什么'), findsNothing);
    expect(find.text('取消'), findsOneWidget);

    // 取消搜索回到发现首页。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('听点什么'), findsOneWidget);
    expect(find.text('试试搜'), findsNothing);
    expect(find.text('酷狗'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发现页未登录点每日推荐/私人FM先引导登录，账号歌单直达我的音乐', (tester) async {
    await _pumpApp(tester);

    expect(find.text('即将上线'), findsNothing);

    await tester.tap(find.text('每日推荐'));
    await tester.pumpAndSettle();
    expect(find.text('请先在「我的」右上角「插件」中启用账号插件'), findsOneWidget);

    await tester.tap(find.text('私人 FM'));
    await tester.pumpAndSettle();
    expect(find.text('请先在「我的」右上角「插件」中启用账号插件'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.drag(find.text('每日推荐'), const Offset(-260, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('账号歌单'));
    await tester.pumpAndSettle();
    expect(find.text('我的音乐'), findsOneWidget);
  });

  testWidgets('QQ 音乐发现页用猜你喜欢替换私人 FM，点卡片进入对应电台', (tester) async {
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendationEntries = <PluginRecommendationEntry>[
        const PluginRecommendationEntry(
          id: 'guess',
          name: '猜你喜欢',
          hint: '选听歌模式和音乐风格，越听越懂你',
          icon: 'heart',
          personal: true,
        ),
      ]
      ..fmTracks = <Track>[kTrackA, kTrackB];
    final active = ActiveAccount(
      state: const AccountState(
        session: AccountSession(
          token: 'plugin:qq',
          userid: 'u-qq',
          nickname: 'QQ 用户',
        ),
        ready: true,
        accountLabel: 'QQ 音乐',
      ),
      pluginId: 'official-qq',
      sourceId: 'qq',
      sourceName: 'QQ 音乐',
      shortName: 'QQ',
      supportsDailyVip: false,
    );
    await _pumpApp(
      tester,
      overrides: pluginAccountOverrides(
        loggedIn: true,
        gateway: gateway,
        accountsNotifier: () =>
            FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
        activeAccountOverride: activeAccountProvider.overrideWith((ref) {
          return active;
        }),
      ),
    );

    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('猜你喜欢'), findsOneWidget);
    expect(find.text('账号歌单'), findsOneWidget);
    expect(find.text('雷达刷歌'), findsNothing);
    expect(find.text('私人 FM'), findsNothing);
    expect(gateway.recommendationEntrySources, <String>['qq']);

    // 账号歌单固定为底部整行 82 高长条，不再和「猜你喜欢」挤两列网格。
    final guessRect = tester.getRect(
      find.ancestor(
        of: find.text('猜你喜欢'),
        matching: find.byType(KesongPressable),
      ),
    );
    final accountRect = tester.getRect(
      find.ancestor(
        of: find.text('账号歌单'),
        matching: find.byType(KesongPressable),
      ),
    );
    expect(accountRect.width, greaterThan(300));
    expect(accountRect.height, inInclusiveRange(70, 90));
    expect(accountRect.top, greaterThan(guessRect.bottom));

    await tester.tap(find.text('猜你喜欢'));
    await tester.pumpAndSettle();
    // 进入频道页先不自动开播，点「开始收听」才向 QQ 电台取流。
    expect(gateway.fmRequestedSources, isEmpty);
    expect(find.text('开始收听'), findsOneWidget);
    await tester.tap(find.text('开始收听'));
    await tester.pumpAndSettle();
    expect(gateway.fmRequestedSources, contains('qq'));
    expect(gateway.fmRequestedChannels, contains('guess'));
    expect(find.text('猜你喜欢'), findsWidgets);
    expect(find.text('私人 FM'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('冷启动先按缓存渲染猜你喜欢，刷新过程不闪回私人 FM', (tester) async {
    const guess = PluginRecommendationEntry(
      id: 'guess',
      name: '猜你喜欢',
      hint: '选听歌模式和音乐风格，越听越懂你',
      icon: 'heart',
      personal: true,
    );
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendationEntries = <PluginRecommendationEntry>[guess];
    final cache = DiscoveryEntriesCache();
    final app = _AppHarness();
    cache.record(app.store, 'qq', <PluginRecommendationEntry>[guess]);
    const qqReady = ActiveAccount(
      state: AccountState(
        session: AccountSession(
          token: 'plugin:qq',
          userid: 'u-qq',
          nickname: 'QQ 用户',
        ),
        ready: true,
        accountLabel: 'QQ 音乐',
      ),
      pluginId: 'official-qq',
      sourceId: 'qq',
      sourceName: 'QQ 音乐',
      shortName: 'QQ',
      supportsDailyVip: false,
    );
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(app.store),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          playerEngineProvider.overrideWithValue(app.engine),
          musicCatalogProvider.overrideWithValue(app.catalog),
          sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
          discoveryEntriesCacheProvider.overrideWithValue(cache),
          ...pluginAccountOverrides(
            loggedIn: true,
            gateway: gateway,
            activeAccountOverride: activeAccountProvider.overrideWith((ref) {
              // 生产环境 activeAccountProvider 会监听来源选择，恢复完成后才会
              // 进入正常展示；测试替身同样监听，避免恢复开关一直没启动。
              ref.watch(activeAccountSourceSelectionProvider);
              return qqReady;
            }),
          ),
        ],
        child: const KesongApp(),
      ),
    );

    // 首帧还不能依赖插件恢复结果，缓存里的「猜你喜欢」应直接出现。
    expect(find.text('猜你喜欢'), findsOneWidget);
    expect(find.text('私人 FM'), findsNothing);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('猜你喜欢'), findsOneWidget, reason: '第 $i 帧不应闪回私人 FM');
      expect(find.text('私人 FM'), findsNothing);
    }
    await tester.pumpAndSettle();
    expect(find.text('猜你喜欢'), findsOneWidget);
    expect(find.text('私人 FM'), findsNothing);
    expect(gateway.recommendationEntrySources, contains('qq'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('冷启动先按上次选中账号渲染私人漫游，不被过渡 QQ 缓存顶成猜你喜欢', (tester) async {
    const guess = PluginRecommendationEntry(
      id: 'guess',
      name: '猜你喜欢',
      hint: '选听歌模式和音乐风格，越听越懂你',
      icon: 'heart',
      personal: true,
    );
    const roam = PluginRecommendationEntry(
      id: 'private',
      name: '私人漫游',
      hint: '按口味连续推荐',
      icon: 'radio',
      personal: true,
    );
    final gateway = FakeCloudGateway()
      ..supportedSources.addAll(<String>['qq', 'netease'])
      ..recommendationEntries = <PluginRecommendationEntry>[roam];
    final cache = DiscoveryEntriesCache(
      initialLastSourceId: 'qq',
      bySource: <String, List<PluginRecommendationEntry>>{
        'qq': <PluginRecommendationEntry>[guess],
        'netease': <PluginRecommendationEntry>[roam],
      },
    );
    final app = _AppHarness();
    const qqReady = ActiveAccount(
      state: AccountState(
        session: AccountSession(
          token: 'plugin:qq',
          userid: 'u-qq',
          nickname: 'QQ 用户',
        ),
        ready: true,
        accountLabel: 'QQ 音乐',
      ),
      pluginId: 'official-qq',
      sourceId: 'qq',
      sourceName: 'QQ 音乐',
      shortName: 'QQ',
      supportsDailyVip: false,
    );
    const neteaseReady = ActiveAccount(
      state: AccountState(
        session: AccountSession(
          token: 'plugin:netease',
          userid: 'u-net',
          nickname: '网易云用户',
        ),
        ready: true,
        accountLabel: '网易云音乐',
      ),
      pluginId: 'official-netease',
      sourceId: 'netease',
      sourceName: '网易云音乐',
      shortName: '网易云',
      supportsDailyVip: false,
    );
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(app.store),
          cacheNativeProvider.overrideWithValue(FakeCacheNative()),
          playerEngineProvider.overrideWithValue(app.engine),
          musicCatalogProvider.overrideWithValue(app.catalog),
          sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
          discoveryEntriesCacheProvider.overrideWithValue(cache),
          initialAccountSourceProvider.overrideWithValue('netease'),
          ...pluginAccountOverrides(
            loggedIn: true,
            gateway: gateway,
            activeAccountOverride: activeAccountProvider.overrideWith((ref) {
              final restored = ref.watch(activeAccountSourceRestoredProvider);
              final selected =
                  ref.watch(activeAccountSourceSelectionProvider)?.trim() ?? '';
              // 模拟冷启动过渡：插件尚未恢复完时先落到先启动的 QQ。
              return restored && selected == 'netease' ? neteaseReady : qqReady;
            }),
          ),
        ],
        child: const KesongApp(),
      ),
    );

    expect(find.text('私人漫游'), findsOneWidget);
    expect(find.text('猜你喜欢'), findsNothing);
    expect(find.text('私人 FM'), findsNothing);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('私人漫游'), findsOneWidget, reason: '第 $i 帧不应闪成别家卡片');
      expect(find.text('猜你喜欢'), findsNothing);
      expect(find.text('私人 FM'), findsNothing);
    }
    await tester.pumpAndSettle();
    expect(find.text('私人漫游'), findsOneWidget);
    expect(find.text('猜你喜欢'), findsNothing);
    expect(gateway.recommendationEntrySources, isNot(contains('qq')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('QQ 音乐点猜你喜欢按 guess 频道开播，切回酷狗恢复私人 FM 卡片', (tester) async {
    final gateway = FakeCloudGateway()
      ..supportedSources.addAll(<String>['qq', 'kugou'])
      ..recommendationEntries = <PluginRecommendationEntry>[
        const PluginRecommendationEntry(
          id: 'guess',
          name: '猜你喜欢',
          hint: '选听歌模式和音乐风格，越听越懂你',
          icon: 'heart',
          personal: true,
        ),
      ]
      ..fmTracks = <Track>[kTrackA, kTrackB];
    final qqActive = ActiveAccount(
      state: const AccountState(
        session: AccountSession(
          token: 'plugin:qq',
          userid: 'u-qq',
          nickname: 'QQ 用户',
        ),
        ready: true,
        accountLabel: 'QQ 音乐',
      ),
      pluginId: 'official-qq',
      sourceId: 'qq',
      sourceName: 'QQ 音乐',
      shortName: 'QQ',
      supportsDailyVip: false,
    );
    final activeState = NotifierProvider<_MutableActiveAccount, ActiveAccount>(
      () => _MutableActiveAccount(qqActive),
    );
    await _pumpApp(
      tester,
      overrides: <Override>[
        ...pluginAccountOverrides(
          loggedIn: true,
          gateway: gateway,
          accountsNotifier: () =>
              FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
          activeAccountOverride: activeAccountProvider.overrideWith(
            (ref) => ref.watch(activeState),
          ),
        ),
      ],
    );

    await tester.tap(find.text('猜你喜欢'));
    await tester.pumpAndSettle();
    // 进入频道页只展示玩法，不自动开播；点「开始收听」才首次取流。
    expect(gateway.fmRequestedSources, isEmpty);
    expect(find.text('开始收听'), findsOneWidget);
    await tester.tap(find.text('开始收听'));
    await tester.pumpAndSettle();
    expect(gateway.fmRequestedChannels, contains('guess'));
    expect(gateway.fmRequestedSources, contains('qq'));

    // 回到发现页并切到酷狗：不再展示 QQ 的两张卡片，恢复经典私人 FM。
    final container = ProviderScope.containerOf(
      tester.element(find.byType(KesongApp)),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    gateway.recommendationEntries = const <PluginRecommendationEntry>[];
    container
        .read(activeState.notifier)
        .set(
          const ActiveAccount(
            state: AccountState(
              session: AccountSession(
                token: 'plugin:kugou',
                userid: 'u1',
                nickname: '小萌',
              ),
              ready: true,
            ),
            pluginId: 'official-kugou',
          ),
        );
    await tester.pumpAndSettle();
    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('私人 FM'), findsOneWidget);
    expect(find.text('雷达刷歌'), findsNothing);
    expect(find.text('猜你喜欢'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('QQ 猜你喜欢进入后展示听歌模式与音乐风格，点风格直接按选项开播', (tester) async {
    const catalog = PluginFmOptionCatalog(
      selectedId: '1000',
      subtitle: '还在忙？选个听歌模式陪你度过夜晚吧～',
      groups: <PluginFmOptionGroup>[
        PluginFmOptionGroup(
          id: 'mode',
          title: '听歌模式',
          layout: 'chips',
          options: <PluginFmOption>[
            PluginFmOption(id: '1001', name: '探索模式'),
            PluginFmOption(id: '1000', name: '默认模式'),
            PluginFmOption(id: '1002', name: '熟悉模式'),
          ],
        ),
        PluginFmOptionGroup(
          id: 'scene',
          title: '音乐风格与场景',
          layout: 'grid',
          options: <PluginFmOption>[
            PluginFmOption(id: '4056', name: '动感DJ'),
            PluginFmOption(id: '6091', name: '古典'),
            PluginFmOption(id: '7108', name: '粤语'),
          ],
        ),
      ],
    );
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendationEntries = <PluginRecommendationEntry>[
        const PluginRecommendationEntry(
          id: 'guess',
          name: '猜你喜欢',
          hint: '选听歌模式和音乐风格，越听越懂你',
          icon: 'heart',
          personal: true,
        ),
      ]
      ..fmOptions = catalog
      ..fmTracks = <Track>[kTrackA, kTrackB];
    final active = ActiveAccount(
      state: const AccountState(
        session: AccountSession(
          token: 'plugin:qq',
          userid: 'u-qq',
          nickname: 'QQ 用户',
        ),
        ready: true,
        accountLabel: 'QQ 音乐',
      ),
      pluginId: 'official-qq',
      sourceId: 'qq',
      sourceName: 'QQ 音乐',
      shortName: 'QQ',
      supportsDailyVip: false,
    );
    await _pumpApp(
      tester,
      overrides: pluginAccountOverrides(
        loggedIn: true,
        gateway: gateway,
        accountsNotifier: () =>
            FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
        activeAccountOverride: activeAccountProvider.overrideWith((ref) {
          return active;
        }),
      ),
    );

    await tester.tap(find.text('猜你喜欢'));
    await tester.pumpAndSettle();
    expect(gateway.fmOptionChannels, <String>['guess']);
    expect(gateway.fmTrackRequests, isEmpty);
    expect(find.text('听歌模式'), findsOneWidget);
    expect(find.text('音乐风格与场景'), findsOneWidget);
    expect(find.text('探索模式'), findsOneWidget);
    expect(find.text('动感DJ'), findsOneWidget);

    await tester.ensureVisible(find.text('动感DJ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('动感DJ'));
    await tester.pumpAndSettle();
    expect(gateway.fmTrackRequests, hasLength(1));
    expect(gateway.fmTrackRequests.single.optionId, '4056');
    expect(tester.takeException(), isNull);
  });

  testWidgets('QQ 猜你喜欢只预览六个风格，展开全部弹层后选择并回显当前风格', (tester) async {
    const catalog = PluginFmOptionCatalog(
      selectedId: '1000',
      groups: <PluginFmOptionGroup>[
        PluginFmOptionGroup(
          id: 'mode',
          title: '听歌模式',
          layout: 'chips',
          options: <PluginFmOption>[
            PluginFmOption(id: '1001', name: '探索模式'),
            PluginFmOption(id: '1000', name: '默认模式'),
            PluginFmOption(id: '1002', name: '熟悉模式'),
          ],
        ),
        PluginFmOptionGroup(
          id: 'scene',
          title: '音乐风格与场景',
          layout: 'grid',
          options: <PluginFmOption>[
            PluginFmOption(id: '7121', name: '助眠'),
            PluginFmOption(id: '7202', name: '暴汗时刻'),
            PluginFmOption(id: '7201', name: '专注'),
            PluginFmOption(id: '4056', name: '动感DJ'),
            PluginFmOption(id: '7220', name: '放假'),
            PluginFmOption(id: '3147', name: '热门'),
            PluginFmOption(id: '3155', name: '新歌'),
            PluginFmOption(id: '7242', name: '深夜emo'),
          ],
        ),
      ],
    );
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendationEntries = <PluginRecommendationEntry>[
        const PluginRecommendationEntry(
          id: 'guess',
          name: '猜你喜欢',
          hint: '选听歌模式和音乐风格，越听越懂你',
          icon: 'heart',
          personal: true,
        ),
      ]
      ..fmOptions = catalog
      ..fmTracks = <Track>[kTrackA, kTrackB];
    final active = ActiveAccount(
      state: const AccountState(
        session: AccountSession(
          token: 'plugin:qq',
          userid: 'u-qq',
          nickname: 'QQ 用户',
        ),
        ready: true,
        accountLabel: 'QQ 音乐',
      ),
      pluginId: 'official-qq',
      sourceId: 'qq',
      sourceName: 'QQ 音乐',
      shortName: 'QQ',
      supportsDailyVip: false,
    );
    await _pumpApp(
      tester,
      overrides: pluginAccountOverrides(
        loggedIn: true,
        gateway: gateway,
        accountsNotifier: () =>
            FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
        activeAccountOverride: activeAccountProvider.overrideWith((ref) {
          return active;
        }),
      ),
    );

    await tester.tap(find.text('猜你喜欢'));
    await tester.pumpAndSettle();
    expect(find.text('助眠'), findsOneWidget);
    expect(find.text('热门'), findsOneWidget);
    expect(find.text('新歌'), findsNothing);
    expect(find.text('深夜emo'), findsNothing);

    final more = find.text('展开全部 8 个音乐风格与场景');
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.text('共 8 个，点一下直接开播'), findsOneWidget);
    expect(find.text('新歌'), findsOneWidget);
    expect(find.text('深夜emo'), findsOneWidget);

    await tester.tap(find.text('深夜emo'));
    await tester.pumpAndSettle();
    expect(find.text('共 8 个，点一下直接开播'), findsNothing);
    expect(gateway.fmTrackRequests, hasLength(1));
    expect(gateway.fmTrackRequests.single.optionId, '7242');
    // 主页面预览里用当前选中的风格替换掉最后一项，并保持只显示六项。
    expect(find.text('深夜emo'), findsOneWidget);
    expect(find.text('热门'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('快捷搜索展示酷狗结果，可清空回到初始态', (tester) async {
    await _pumpApp(tester);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();

    expect(find.text('“稻香” · 3 个源 · 2 首'), findsOneWidget);
    expect(find.text('酷狗 2'), findsOneWidget);
    expect(find.text('QQ 音乐 0'), findsOneWidget);
    expect(find.text('酷我 0'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('周杰伦 · 魔杰座'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();

    expect(find.text('试试搜'), findsOneWidget);
    expect(find.text('“稻香” · 3 个源 · 2 首'), findsNothing);
    expect(find.text('清空'), findsOneWidget);
  });

  testWidgets('搜索无结果展示空态，可一键换关键词', (tester) async {
    final app = _AppHarness();
    app.kugou.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[], total: 0);
    await _pumpApp(tester, harness: app);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();

    expect(find.text('没找到“稻香”'), findsOneWidget);
    expect(find.text('换个关键词'), findsOneWidget);

    await tester.tap(find.text('换个关键词'));
    await tester.pumpAndSettle();

    expect(find.text('试试搜'), findsOneWidget);
    expect(find.text('没找到“稻香”'), findsNothing);
  });

  testWidgets('搜索加载失败展示错误态，可重试恢复', (tester) async {
    final app = _AppHarness();
    var calls = 0;
    app.kugou.onSearch = (keyword) async {
      calls++;
      if (calls == 1) throw const SourceException('搜索接口开小差了');
      return SearchResult(tracks: <Track>[kTrackA], total: 1);
    };
    await _pumpApp(tester, harness: app);
    await _openSearch(tester);
    await tester.tap(find.text('酷狗').first);
    await tester.pump();

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();

    expect(find.text('搜索没成功'), findsOneWidget);
    expect(find.textContaining('搜索接口开小差了'), findsOneWidget);

    await tester.tap(find.text('再试一次'));
    await tester.pumpAndSettle();

    expect(calls, 2);
    expect(find.text('“稻香” · 酷狗 · 1 首'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('三源结果并排合并、标出多源歌曲，切换筛选只搜指定源', (tester) async {
    final app = _AppHarness();
    app.qq.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[kQqTrackA, kQqTrackLive], total: 2);
    app.kuwo.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[kKuwoTrackA], total: 1);
    await _pumpApp(tester, harness: app);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();

    expect(find.text('“稻香” · 3 个源 · 5 首'), findsOneWidget);
    expect(find.text('酷狗 2'), findsOneWidget);
    expect(find.text('QQ 音乐 2'), findsOneWidget);
    expect(find.text('酷我 1'), findsOneWidget);
    // 稻香在三个源都有：主条目标出另外两个源。
    expect(find.text('+2 源'), findsOneWidget);

    await tester.tap(find.text('QQ').first);
    await tester.pumpAndSettle();
    expect(find.text('“稻香” · QQ 音乐 · 2 首'), findsOneWidget);
    expect(find.text('酷狗 2'), findsNothing);
    expect(find.text('稻香 (Live)'), findsOneWidget);

    await tester.tap(find.text('酷狗').first);
    await tester.pumpAndSettle();
    expect(find.text('“稻香” · 酷狗 · 2 首'), findsOneWidget);
    expect(find.text('稻香 (Live)'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('单源没结果时可一键搜全部音源并保留关键词', (tester) async {
    final app = _AppHarness();
    app.kugou.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[], total: 0);
    app.qq.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[kQqTrackA], total: 1);
    app.kuwo.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[], total: 0);
    await _pumpApp(tester, harness: app);
    await _openSearch(tester);
    await tester.tap(find.text('酷狗').first);
    await tester.pump();
    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();

    expect(find.text('没找到“稻香”'), findsOneWidget);
    expect(find.text('换个关键词'), findsOneWidget);
    await tester.tap(find.text('搜全部音源'));
    await tester.pumpAndSettle();

    expect(find.text('“稻香” · 3 个源 · 1 首'), findsOneWidget);
    expect(find.text('QQ 音乐 1'), findsOneWidget);
    expect(find.text('周杰伦 · 魔杰座'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('单源搜索失败时可直接切到全部音源', (tester) async {
    final app = _AppHarness();
    app.kugou.onSearch = (keyword) async => throw const SourceException('酷狗挂了');
    app.qq.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[kQqTrackA], total: 1);
    app.kuwo.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[], total: 0);
    await _pumpApp(tester, harness: app);
    await _openSearch(tester);
    await tester.tap(find.text('酷狗').first);
    await tester.pump();
    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();

    expect(find.text('搜索没成功'), findsOneWidget);
    expect(find.text('再试一次'), findsOneWidget);
    await tester.tap(find.text('搜全部音源'));
    await tester.pumpAndSettle();

    expect(find.text('QQ 音乐 1'), findsOneWidget);
    expect(find.text('周杰伦 · 魔杰座'), findsOneWidget);
    expect(find.text('搜索没成功'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('一个音源失败时保留其他源结果，并可重试补齐', (tester) async {
    final app = _AppHarness();
    app.qq.onSearch = (keyword) async => throw const SourceException('QQ 超时');
    await _pumpApp(tester, harness: app);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();

    expect(find.text('“稻香” · 2 个源 · 2 首'), findsOneWidget);
    expect(find.text('QQ 音乐 未响应'), findsOneWidget);
    expect(find.text('QQ 音乐 没搜成，先显示其余音源的结果'), findsOneWidget);
    final retrySize = tester.getSize(
      find.byKey(const ValueKey<String>('search-partial-retry')),
    );
    expect(retrySize.height, greaterThanOrEqualTo(44));
    expect(retrySize.width, greaterThanOrEqualTo(44));

    app.qq.onSearch = (keyword) async =>
        SearchResult(tracks: <Track>[kQqTrackA], total: 1);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('“稻香” · 3 个源 · 3 首'), findsOneWidget);
    expect(find.text('QQ 音乐 未响应'), findsNothing);
    expect(find.text('+1 源'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('输入停顿后自动搜索，搜索词进历史并可清空', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '晴天');
    await tester.pump(const Duration(milliseconds: 300));
    // 防抖时间没到，还没发出搜索。
    expect(find.text('试试搜'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 220));
    await tester.pumpAndSettle();
    expect(find.text('“晴天” · 3 个源 · 2 首'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(find.text('清空'), findsOneWidget);
    // 历史区和快捷区各有一个「晴天」。
    expect(find.text('晴天'), findsNWidgets(2));

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.text('还没有搜索记录'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
  });

  testWidgets('输入关键词并提交搜索，清空后回到初始态', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '青花瓷');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('“青花瓷” · 3 个源 · 2 首'), findsOneWidget);

    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();

    expect(find.text('试试搜'), findsOneWidget);
  });

  testWidgets('点搜索结果进入播放页，点封面切歌词，返回后出现迷你播放条', (tester) async {
    final app = await _pumpApp(tester);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('周杰伦 · 魔杰座'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(PlayerPage), findsOneWidget);
    expect(find.text('正在播放'), findsOneWidget);
    expect(find.text('搜索'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
    expect(find.text('酷狗 · 高品'), findsOneWidget);
    expect(app.engine.loads, hasLength(1));
    expect(app.engine.loads.single.title, '稻香');

    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(LyricStage), findsOneWidget);
    expect(find.text('上下拖动预览 · 点箭头跳转 · 轻点返回封面'), findsOneWidget);
    expect(find.text('校准'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(PlayerPage), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(find.text('稻香'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词页系统返回先回封面，再返回才关闭播放页', (tester) async {
    await _pumpApp(tester);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('周杰伦 · 魔杰座'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LyricStage), findsOneWidget);

    // 第一次系统返回：只从歌词页回到封面，播放页还在。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(find.byType(LyricStage), findsNothing);

    // 第二次系统返回：关闭播放页回到首页。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页左缘向右滑：歌词页先回封面，封面页再滑关闭播放页', (tester) async {
    await _pumpApp(tester);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('周杰伦 · 魔杰座'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));

    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LyricStage), findsOneWidget);

    // 歌词页：从屏幕左缘向内滑，先回到封面，不切歌也不关播放页。
    await tester.timedDragFrom(
      const Offset(8, 420),
      const Offset(150, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(find.byType(LyricStage), findsNothing);

    // 封面页：再从左边向内滑，关闭播放页。
    await tester.timedDragFrom(
      const Offset(8, 420),
      const Offset(150, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS 播放页走原生转场：左缘右滑直接返回，普通横滑仍能切歌', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final app = await _pumpApp(tester);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('周杰伦 · 魔杰座'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsOneWidget);

    // 非左缘的普通横滑仍然切下一首。
    await tester.timedDrag(
      find.descendant(of: find.byType(PlayerPage), matching: find.text('稻香')),
      const Offset(-150, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(app.engine.loads.last.title, '晴天');

    // 左缘右滑交给系统原生返回手势，关闭播放页。
    await tester.timedDragFrom(
      const Offset(6, 420),
      const Offset(180, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页小播放条支持上一首、下一首', (tester) async {
    final app = await _pumpApp(tester);
    final ctx = tester.element(find.byType(MiniPlayer));
    final container = ProviderScope.containerOf(ctx, listen: false);
    await container
        .read(playerControllerProvider.notifier)
        .playTrack(kTrackA, queue: <Track>[kTrackA, kTrackB], index: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.bySemanticsLabel('上一首'), findsOneWidget);
    expect(find.bySemanticsLabel('下一首'), findsOneWidget);
    expect(find.bySemanticsLabel('暂停'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('下一首'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(container.read(playerControllerProvider).track?.id, kTrackB.id);
    expect(find.text('晴天'), findsWidgets);
    expect(app.engine.loads.last.title, '晴天');

    await tester.tap(find.bySemanticsLabel('上一首'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(container.read(playerControllerProvider).track?.id, kTrackA.id);
    expect(app.engine.loads.last.title, '稻香');
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换「我的」保留搜索页状态，设置页可切换深色主题并写入本地', (tester) async {
    final app = await _pumpApp(tester);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('账号插件未启用'), findsOneWidget);
    expect(find.text('去启用'), findsWidgets);
    expect(find.byTooltip('设置与外观'), findsOneWidget);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
    expect(find.text('设置与外观'), findsOneWidget);

    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();

    final ctx = tester.element(find.text('设置与外观'));
    expect(Theme.of(ctx).brightness, Brightness.dark);
    expect(
      ProviderScope.containerOf(ctx).read(appSettingsProvider).themeMode,
      ThemeMode.dark,
    );
    expect(app.store.values[kAppSettingsKey], contains('"themeMode":"dark"'));
    expect(find.text('2.0.0 · M0 底座'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首帧预读超时后迟到的本地皮肤会在首帧后补挂', (tester) async {
    final pending = Completer<AppSettings>();
    await _pumpApp(tester, initialLoad: pending.future);
    final firstCtx = tester.element(find.text('听点什么'));
    expect(
      Theme.of(firstCtx).extension<KesongColors>()?.style,
      KesongThemeStyle.cream,
    );

    pending.complete(
      const AppSettings(
        themeStyle: KesongThemeStyle.jelly,
        themeMode: ThemeMode.dark,
      ),
    );
    await tester.pumpAndSettle();
    final ctx = tester.element(find.text('听点什么'));
    expect(Theme.of(ctx).extension<KesongColors>(), KesongColors.jellyDark);
    expect(Theme.of(ctx).brightness, Brightness.dark);
  });

  testWidgets('主题风格选择卡各自画出奶油烘焙与琉璃果冻的场景预览', (tester) async {
    await _pumpApp(tester);
    await _openSettings(tester);

    final creamScene = find.byKey(
      const ValueKey<String>('theme-style-scene-cream'),
    );
    final jellyScene = find.byKey(
      const ValueKey<String>('theme-style-scene-jelly'),
    );
    expect(creamScene, findsOneWidget);
    expect(jellyScene, findsOneWidget);
    expect(
      find.descendant(of: creamScene, matching: find.byType(Image)),
      findsNWidgets(3),
    );
    expect(
      find.descendant(of: jellyScene, matching: find.byType(Image)),
      findsNWidgets(2),
    );
    final jellyImages = tester
        .widgetList<Image>(
          find.descendant(of: jellyScene, matching: find.byType(Image)),
        )
        .map((image) => assetNameOf(image.image)!)
        .toList();
    expect(
      jellyImages.every((name) => name.startsWith('assets/mascot/jelly/')),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页切换主题风格为琉璃果冻会立即换肤并写入本地', (tester) async {
    final app = await _pumpApp(tester);

    await _openSettings(tester);
    expect(find.text('主题风格'), findsOneWidget);

    await tester.tap(find.text('琉璃果冻'));
    await tester.pumpAndSettle();

    ThemeData currentTheme() => Theme.of(tester.element(find.text('设置与外观')));
    expect(
      currentTheme().extension<KesongColors>()?.style,
      KesongThemeStyle.jelly,
    );
    expect(
      ProviderScope.containerOf(tester.element(find.text('设置与外观')))
          .read(appSettingsProvider)
          .themeStyle,
      KesongThemeStyle.jelly,
    );
    expect(app.store.values[kAppSettingsKey], contains('"themeStyle":"jelly"'));

    // 琉璃果冻再叠加浅色/深色，两套色板都能正确挂载。
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    expect(currentTheme().extension<KesongColors>(), KesongColors.jellyLight);

    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(currentTheme().brightness, Brightness.dark);
    expect(currentTheme().extension<KesongColors>(), KesongColors.jellyDark);

    // 切回奶油烘焙立即生效，深色保持不变。
    await tester.tap(find.text('奶油烘焙'));
    await tester.pumpAndSettle();
    expect(currentTheme().extension<KesongColors>(), KesongColors.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发现页展示三只酥酥与引导语，奶油与琉璃共用问候式品牌头', (tester) async {
    await _pumpApp(tester);
    expect(find.byType(KesongMascot), findsNWidgets(3));
    expect(find.text('想听什么就点一下搜索，酥酥帮你找～'), findsOneWidget);
    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('可颂音乐 · 耳朵的小面包房'), findsOneWidget);

    await _openSettings(tester);
    await tester.tap(find.text('琉璃果冻'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();

    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('可颂音乐 · 耳朵的小面包房'), findsOneWidget);
    expect(find.byType(KesongMascot), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('有最近播放时发现页出现「接着听」，点封面卡能直接起播', (tester) async {
    final app = _AppHarness();
    await app.store.setString(
      kLibraryStorageKey,
      jsonEncode(<String, Object?>{
        'recents': <Object?>[kTrackA.toJson(), kTrackB.toJson()],
      }),
    );
    await _pumpApp(tester, harness: app);

    expect(find.text('接着听'), findsOneWidget);
    expect(find.text('最近播放'), findsOneWidget);
    expect(find.text('点一下封面，酥酥帮你放首歌～'), findsOneWidget);
    expect(find.text('稻香'), findsWidgets);
    expect(find.text('晴天'), findsWidgets);

    await tester.tap(find.text('稻香').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('正在播放'), findsOneWidget);
    expect(find.text('稻香'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页调整歌词字号会立即生效并落盘', (tester) async {
    final app = await _pumpApp(tester);

    await _openSettings(tester);
    await tester.scrollUntilVisible(
      find.text('较大'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('歌词字号'), findsOneWidget);
    expect(find.text('春风再美也比不上你的笑'), findsOneWidget);
    expect(find.bySemanticsLabel('歌词字号：较大'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('歌词字号：较大'));
    await tester.pumpAndSettle();

    final ctx = tester.element(find.text('歌词字号'));
    expect(
      ProviderScope.containerOf(ctx).read(appSettingsProvider).lyricTextSize,
      LyricTextSize.large,
    );
    expect(
      app.store.values[kAppSettingsKey],
      contains('"lyricTextSize":"large"'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页可关闭本地音乐在线补封面并立即落盘', (tester) async {
    final app = await _pumpApp(tester);

    await _openSettings(tester);
    await tester.scrollUntilVisible(
      find.text('本地音乐在线补封面'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('本地音乐在线补歌词'), findsOneWidget);
    expect(find.text('本地音乐在线补封面'), findsOneWidget);
    final switchFinder = find.descendant(
      of: find.byKey(
        const ValueKey<String>('settings-local-online-cover-switch'),
      ),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(switchFinder);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(switchFinder).value, isTrue);

    await tester.tap(switchFinder);
    await tester.pumpAndSettle();

    final ctx = tester.element(find.text('本地音乐在线补封面'));
    expect(
      ProviderScope.containerOf(ctx)
          .read(appSettingsProvider)
          .localOnlineCoverFallback,
      isFalse,
    );
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(
      app.store.values[kAppSettingsKey],
      contains('"localOnlineCoverFallback":false'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页上滑展开歌词，下滑收起播放页', (tester) async {
    final app = await _pumpApp(tester);
    await _openSearch(tester);

    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('周杰伦 · 魔杰座'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsOneWidget);

    await tester.fling(find.text('稻香'), const Offset(0, -260), 1400);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LyricStage), findsOneWidget);

    // 从歌词页点「封面」回到封面页，再下滑收起。
    await tester.tap(find.text('封面'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LyricStage), findsNothing);

    await tester.fling(find.text('稻香'), const Offset(0, 260), 1400);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(app.engine.loads, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('体验开关（触感、滑动切页、减弱动效）生效并持久于本次会话', (tester) async {
    await _pumpApp(tester);

    await _openSettings(tester);
    await tester.scrollUntilVisible(
      find.text('减弱动效'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    // 列表变长后滚到此处时，第一行可能落在吸顶页头下面，先把它带回可视区。
    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('settings-haptics-switch')),
    );
    await tester.pumpAndSettle();

    final switches = find.byType(Switch);
    // 体验分组现有 4 个开关：触感反馈、底栏显示本地音乐、左右滑动切换页面、减弱动效。
    expect(switches, findsNWidgets(4));
    Switch switchOf(String key) => tester.widget<Switch>(
      find.descendant(
        of: find.byKey(ValueKey<String>(key)),
        matching: find.byType(Switch),
      ),
    );
    Finder switchFinder(String key) => find.descendant(
      of: find.byKey(ValueKey<String>(key)),
      matching: find.byType(Switch),
    );

    await tester.tap(switchFinder('settings-haptics-switch'));
    await tester.pumpAndSettle();
    await tester.tap(switchFinder('settings-reduce-motion-switch'));
    await tester.pumpAndSettle();
    await tester.tap(switchFinder('settings-swipe-switch'));
    await tester.pumpAndSettle();

    final ctx = tester.element(find.text('设置与外观'));
    final settings = ProviderScope.containerOf(ctx).read(appSettingsProvider);
    expect(settings.hapticsEnabled, isFalse);
    expect(settings.reduceMotion, isTrue);
    expect(settings.swipeSwitchEnabled, isFalse);
    expect(switchOf('settings-swipe-switch').value, isFalse);

    // 点整行文字也能切换开关，不用非得精准戳到右侧小开关。
    await tester.tap(find.text('触感反馈'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('减弱动效'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('左右滑动切换页面'));
    await tester.pumpAndSettle();
    final afterRowTap = ProviderScope.containerOf(ctx)
        .read(appSettingsProvider);
    expect(afterRowTap.hapticsEnabled, isTrue);
    expect(afterRowTap.reduceMotion, isFalse);
    expect(afterRowTap.swipeSwitchEnabled, isTrue);
  });

  testWidgets('设置页不暴露开发者入口，第三方组件许可收在页脚小字', (tester) async {
    await _pumpApp(tester);

    await _openSettings(tester);
    expect(find.text('开发者'), findsNothing);
    expect(find.text('设计系统预览'), findsNothing);
    expect(find.text('开源许可'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('第三方组件许可'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('第三方组件许可'));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    expect(find.textContaining('仅列示所用第三方组件的许可声明'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页收敛为四个分组，版本号只在关于卡出现一次', (tester) async {
    await _pumpApp(tester);

    await _openSettings(tester);

    expect(find.text('外观'), findsOneWidget);
    expect(find.text('播放'), findsOneWidget);
    // 旧版独立的「歌词 / 音质 / 推荐」分组已并入「播放」。
    expect(find.text('歌词'), findsNothing);
    expect(find.text('音质'), findsNothing);
    expect(find.text('推荐'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('体验'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('体验'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('关于'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('关于'), findsOneWidget);
    // 版本紧跟「关于」分组标题左侧排布，不再单独占功能行；品牌信息收进页脚。
    expect(find.text('版本'), findsNothing);
    final versionFinder = find.textContaining(RegExp(r'^v\d+\.\d+\.\d+'));
    expect(versionFinder, findsOneWidget);
    final aboutRect = tester.getRect(find.text('关于'));
    final versionRect = tester.getRect(versionFinder);
    expect(versionRect.left, greaterThan(aboutRect.right));
    expect(versionRect.left - aboutRect.right, lessThan(24));
    expect(versionRect.center.dx, lessThan(390 / 2));
    expect(find.text('官网'), findsOneWidget);
    expect(find.text('开源主页'), findsOneWidget);
    expect(find.text('可颂音乐'), findsNothing);
    expect(find.textContaining(RegExp(r'^可颂 \d')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页固定头部带毛玻璃与底部分隔线，滚动后不贴内容', (tester) async {
    await _pumpApp(tester);

    await _openSettings(tester);

    final header = find.byKey(const ValueKey<String>('settings-sticky-header'));
    expect(header, findsOneWidget);
    expect(
      find.descendant(of: header, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    final topBefore = tester.getRect(header);
    final listBefore = tester.getRect(find.byType(ListView));
    expect(listBefore.top, greaterThanOrEqualTo(topBefore.bottom));

    await tester.drag(find.byType(ListView), const Offset(0, -420));
    await tester.pumpAndSettle();
    expect(header, findsOneWidget);
    expect(tester.getRect(header).top, topBefore.top);
    expect(
      tester.getRect(find.byType(ListView)).top,
      greaterThanOrEqualTo(tester.getRect(header).bottom),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页分段控件触控高度不低于 44 且即时生效', (tester) async {
    final app = await _pumpApp(tester);

    await _openSettings(tester);

    final darkOption = find.bySemanticsLabel('主题：深色');
    expect(darkOption, findsOneWidget);
    expect(tester.getSize(darkOption).height, greaterThanOrEqualTo(44));
    await tester.tap(darkOption);
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.text('设置与外观'))).brightness,
      Brightness.dark,
    );

    await tester.scrollUntilVisible(
      find.text('歌词字号'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final lyricLarge = find.bySemanticsLabel('歌词字号：较大');
    expect(tester.getSize(lyricLarge).height, greaterThanOrEqualTo(44));
    await tester.tap(lyricLarge);
    await tester.pumpAndSettle();
    expect(
      ProviderScope.containerOf(tester.element(find.text('歌词字号')))
          .read(appSettingsProvider)
          .lyricTextSize,
      LyricTextSize.large,
    );

    await tester.scrollUntilVisible(
      find.text('音质偏好'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final qualityHigh = find.bySemanticsLabel('音质偏好：高品优先');
    expect(tester.getSize(qualityHigh).height, greaterThanOrEqualTo(44));
    expect(
      app.store.values[kAppSettingsKey],
      contains('"lyricTextSize":"large"'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('360dp 窄屏 + 大字体下设置页滚动到底无溢出', (tester) async {
    await _pumpApp(tester);
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();

    await _openSettings(tester);
    expect(find.text('设置与外观'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('第三方组件许可'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('第三方组件许可'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设计系统预览页仍可通过内部路由打开且没有布局溢出', (tester) async {
    await _pumpApp(tester);

    await _openSettings(tester);
    GoRouter.of(tester.element(find.text('设置与外观'))).push('/design');
    await tester.pump();
    // 设计系统页有循环骨架屏动画，不能用 pumpAndSettle，改为手动推进转场。
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('设计系统'), findsOneWidget);
    expect(find.text('色彩令牌'), findsOneWidget);

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('加载态 · 骨架屏'),
      300,
      scrollable: scrollable,
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('加载态 · 骨架屏'), findsOneWidget);
    expect(find.byType(KesongSkeleton), findsWidgets);

    await tester.scrollUntilVisible(
      find.text('空状态'),
      300,
      scrollable: scrollable,
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('这里还没有内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('返回按钮从设置页回到「我的」', (tester) async {
    await _pumpApp(tester);
    await _openSettings(tester);
    expect(find.text('设置与外观'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('我的音乐'), findsOneWidget);
  });

  testWidgets('设置页切换音质偏好会立即落盘并切换说明文案', (tester) async {
    final app = await _pumpApp(tester);

    await _openSettings(tester);
    await tester.scrollUntilVisible(
      find.text('音质偏好'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('无损优先'), findsOneWidget);
    expect(find.text('高品优先'), findsOneWidget);
    expect(find.text('标准省流'), findsOneWidget);
    expect(find.text('FLAC'), findsOneWidget);
    expect(find.text('320K'), findsOneWidget);
    expect(find.text('128K'), findsOneWidget);
    expect(find.bySemanticsLabel('音质偏好：标准省流'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('音质偏好：标准省流'));
    await tester.pumpAndSettle();

    final ctx = tester.element(find.text('音质偏好'));
    expect(
      ProviderScope.containerOf(ctx)
          .read(appSettingsProvider)
          .qualityPreference,
      AudioQualityPreference.standard,
    );
    expect(
      app.store.values[kAppSettingsKey],
      contains('"qualityPreference":"standard"'),
    );
    expect(find.text('选较低码率，省流量'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自动检查发现新版：我的 tab、我的页更新条与关于行轻提示，点查看直接打开面板', (tester) async {
    final network = _FakeUpdateNetwork()
      ..manifestText = _updateManifestJson(
        version: '2.1.0',
        build: 2,
        notes: '自动检查测试说明',
      );
    await _pumpApp(
      tester,
      autoUpdateCheck: true,
      updateNetwork: network,
      settle: false,
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(network.fetchCalls, 1);

    // 发现页保持干净：没有更新横幅，只有底部「我的」tab 的小圆点。
    expect(find.byKey(const Key('library-update-banner')), findsNothing);
    expect(find.textContaining('可更新'), findsNothing);
    expect(find.byKey(const Key('nav-update-dot')), findsOneWidget);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-update-banner')), findsOneWidget);
    expect(find.text('可颂音乐 2.1.0 可更新'), findsOneWidget);
    expect(find.byKey(const Key('settings-update-dot')), findsOneWidget);
    expect(find.byKey(const Key('library-plugins-entry')), findsOneWidget);
    expect(find.byKey(const Key('library-plugins-entry-dot')), findsNothing);

    // 点更新条进入更新面板，复用已拿到的状态，不再重复请求清单。
    await tester.tap(find.text('可颂音乐 2.1.0 可更新'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-sheet')), findsOneWidget);
    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('自动检查测试说明'), findsOneWidget);
    expect(network.fetchCalls, 1);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-sheet')), findsNothing);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('检查更新'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('有新版本 2.1.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭更新条忽略当前版本：提示全部消失，手动检查仍能看到新版', (tester) async {
    final network = _FakeUpdateNetwork()
      ..manifestText = _updateManifestJson(version: '2.1.0', build: 2);
    final app = await _pumpApp(
      tester,
      autoUpdateCheck: true,
      updateNetwork: network,
      settle: false,
    );
    await tester.pump();
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-update-banner')), findsOneWidget);

    await tester.tap(find.byKey(const Key('library-update-dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-update-banner')), findsNothing);
    expect(find.byKey(const Key('settings-update-dot')), findsNothing);
    expect(find.byKey(const Key('nav-update-dot')), findsNothing);
    final meta = UpdateMeta.decode(app.store.values[kUpdateMetaKey]);
    expect(meta.dismissedVersion, '2.1.0+2');

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('检查更新'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('有新版本'), findsNothing);

    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-sheet')), findsOneWidget);
    expect(find.text('发现新版本'), findsOneWidget);
    expect(network.fetchCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自动检查失败完全静默，不打扰页面；手动检查才显示失败原因', (tester) async {
    final network = _FakeUpdateNetwork()
      ..fetchError = const UpdateException('网络连接失败，请检查网络后重试');
    await _pumpApp(
      tester,
      autoUpdateCheck: true,
      updateNetwork: network,
      settle: false,
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(network.fetchCalls, 1);
    expect(find.byKey(const Key('nav-update-dot')), findsNothing);
    expect(find.textContaining('网络连接失败'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);

    await _openSettings(tester);
    await tester.scrollUntilVisible(
      find.text('检查更新'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();
    expect(network.fetchCalls, 2);
    expect(find.text('检查更新没成功'), findsOneWidget);
    expect(find.text('网络连接失败，请检查网络后重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('回到前台按间隔节流补查更新，间隔内不重复请求', (tester) async {
    var now = DateTime(2026, 12, 19, 10);
    final network = _FakeUpdateNetwork()
      ..manifestText = _updateManifestJson(version: '1.0.0', build: 1);
    await _pumpApp(
      tester,
      autoUpdateCheck: true,
      updateNetwork: network,
      updateClock: () => now,
      settle: false,
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(network.fetchCalls, 1);

    now = now.add(const Duration(minutes: 5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(network.fetchCalls, 1);

    now = now.add(const Duration(hours: 12));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(network.fetchCalls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360dp 窄屏 + 大字体下更新条与关于行版本提示不溢出', (tester) async {
    final network = _FakeUpdateNetwork()
      ..manifestText = _updateManifestJson(version: '2.10.0', build: 3);
    await _pumpApp(
      tester,
      autoUpdateCheck: true,
      updateNetwork: network,
      settle: false,
    );
    await tester.pump();
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-update-banner')), findsOneWidget);
    expect(find.text('可颂音乐 2.10.0 可更新'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('检查更新'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('有新版本 2.10.0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  // ── 发现 / 我的 左右滑动切页 ──────────────────────────────────────────

  testWidgets('发现与我的支持整页跟手左右滑动切换，切走再回搜索词与结果都还在', (tester) async {
    await _pumpApp(tester);
    await _openSearch(tester);
    await tester.enterText(find.byType(TextField), '稻香');
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pumpAndSettle();
    expect(find.text('“稻香” · 3 个源 · 2 首'), findsOneWidget);

    final navCenter = tester.getCenter(find.text('发现'));
    final gesture = await tester.startGesture(const Offset(320, 320));
    await tester.pump();
    var stamp = Duration.zero;
    for (var i = 0; i < 5; i++) {
      stamp += const Duration(milliseconds: 16);
      await gesture.moveBy(const Offset(-20, 0), timeStamp: stamp);
      await tester.pump(const Duration(milliseconds: 16));
    }

    // 跟手：两页同时在场上，发现页左移出屏、我的页从右侧滑进来，底栏保持不动。
    const summary = '“稻香” · 3 个源 · 2 首';
    expect(find.text(summary), findsOneWidget);
    expect(find.text('我的音乐'), findsOneWidget);
    expect(tester.getTopLeft(find.text(summary)).dx, lessThan(0));
    expect(tester.getTopLeft(find.text('我的音乐')).dx, lessThan(390));
    expect(
      tester.getCenter(find.text('发现')).dx,
      moreOrLessEquals(navCenter.dx, epsilon: 0.01),
    );

    for (var i = 0; i < 6; i++) {
      stamp += const Duration(milliseconds: 16);
      await gesture.moveBy(const Offset(-20, 0), timeStamp: stamp);
      await tester.pump(const Duration(milliseconds: 16));
    }
    stamp += const Duration(milliseconds: 16);
    await gesture.up(timeStamp: stamp);
    await tester.pumpAndSettle();

    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text(summary), findsNothing);

    // 在我的页右滑回发现：搜索词和搜索结果原样保留（分支保活）。
    await _dragHorizontal(tester, const Offset(120, 420), 200);
    expect(find.text(summary), findsOneWidget);
    expect(find.text('我的音乐'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      '稻香',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('滑动切页按 1/4 屏宽和甩动速度判定，慢速小幅拖动会回弹', (tester) async {
    await _pumpApp(tester);
    // 发现页继续往右滑：没有上一页，橡皮筋回弹。
    await _dragHorizontal(tester, const Offset(120, 320), 200);
    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('我的音乐'), findsNothing);

    // 慢速拖 50px（约 13% 屏宽）不过阈值，回弹。
    await _dragHorizontal(
      tester,
      const Offset(320, 320),
      -50,
      steps: 10,
      stepDuration: const Duration(milliseconds: 50),
    );
    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('我的音乐'), findsNothing);

    // 慢速拖 140px（约 36% 屏宽）过阈值，哪怕没甩也切换。
    await _dragHorizontal(
      tester,
      const Offset(320, 320),
      -140,
      steps: 14,
      stepDuration: const Duration(milliseconds: 35),
    );
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('想听点什么？'), findsNothing);

    // 我的页慢速小幅右拖：回弹留在我的。
    await _dragHorizontal(
      tester,
      const Offset(80, 420),
      50,
      steps: 10,
      stepDuration: const Duration(milliseconds: 50),
    );
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('想听点什么？'), findsNothing);

    // 快速甩一下（位移不到阈值但甩速够）也能切回发现。
    await _dragHorizontal(
      tester,
      const Offset(80, 420),
      80,
      steps: 5,
      stepDuration: const Duration(milliseconds: 10),
    );
    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('我的音乐'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('屏幕左右边缘 20dp 内起手横滑不切页，离开边缘后正常', (tester) async {
    await _pumpApp(tester);
    // 右边缘起手左滑（位移已超阈值），被边缘保护拦住。
    await _dragHorizontal(
      tester,
      const Offset(386, 320),
      -140,
      steps: 14,
      stepDuration: const Duration(milliseconds: 35),
    );
    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('我的音乐'), findsNothing);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('我的音乐'), findsOneWidget);

    // 左边缘起手右滑，同样不切回发现。
    await _dragHorizontal(
      tester,
      const Offset(4, 420),
      140,
      steps: 14,
      stepDuration: const Duration(milliseconds: 35),
    );
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('想听点什么？'), findsNothing);

    // 离左边缘稍远（30dp）起手右滑就能正常切回。
    await _dragHorizontal(
      tester,
      const Offset(30, 420),
      140,
      steps: 14,
      stepDuration: const Duration(milliseconds: 35),
    );
    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('我的音乐'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭左右滑动切换页面后横滑不切页，底部导航仍可切', (tester) async {
    await _pumpApp(tester);
    final ctx = tester.element(
      find.byKey(const ValueKey<String>('kesong-branch-pager')),
    );
    ProviderScope.containerOf(ctx)
        .read(appSettingsProvider.notifier)
        .setSwipeSwitchEnabled(false);
    await tester.pumpAndSettle();

    await _dragHorizontal(tester, const Offset(320, 320), -220);
    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('我的音乐'), findsNothing);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('想听点什么？'), findsNothing);

    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(find.text('想听点什么？'), findsOneWidget);
  });

  testWidgets('开启减弱动效时横滑不跟手，松手直接切页', (tester) async {
    await _pumpApp(tester);
    final ctx = tester.element(
      find.byKey(const ValueKey<String>('kesong-branch-pager')),
    );
    ProviderScope.containerOf(ctx)
        .read(appSettingsProvider.notifier)
        .setReduceMotion(true);
    await tester.pump();

    final discoveryLeft = tester.getTopLeft(find.text('想听点什么？'));
    final gesture = await tester.startGesture(const Offset(320, 320));
    await tester.pump();
    // 慢速拖 160px（无甩速、但超过 1/4 屏宽）。
    for (var i = 0; i < 16; i++) {
      await gesture.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 35));
    }
    // 不跟手：拖动途中页面纹丝不动，分支也还没切。
    expect(tester.getTopLeft(find.text('想听点什么？')), discoveryLeft);
    expect(find.text('我的音乐'), findsNothing);

    await gesture.up();
    await tester.pump();
    // 松手一帧内直接切到我的，不用等 380ms 的过渡动画。
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('想听点什么？'), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('页内横向列表优先：在可滚动的音源筛选条上横滑只滚列表不切分支', (tester) async {
    await _pumpApp(tester);
    // 收到 340dp 让 3 个音源胶囊超出屏宽，筛选条变成真正可横向滚动的列表。
    tester.view.physicalSize = const Size(340 * 3, 740 * 3);
    await tester.pumpAndSettle();
    await _openSearch(tester);
    await tester.enterText(find.byType(TextField), '晴天');
    await tester.pump(const Duration(milliseconds: 520));
    await tester.pumpAndSettle();
    expect(find.text('“晴天” · 3 个源 · 2 首'), findsOneWidget);

    final chipBar = find
        .byWidgetPredicate(
          (w) =>
              w is SingleChildScrollView &&
              w.scrollDirection == Axis.horizontal,
        )
        .first;
    final scrollable = find.descendant(
      of: chipBar,
      matching: find.byType(Scrollable),
    );
    final before = tester.state<ScrollableState>(scrollable).position.pixels;
    final rect = tester.getRect(chipBar);
    await _dragHorizontal(
      tester,
      rect.center,
      -120,
      steps: 12,
      stepDuration: const Duration(milliseconds: 16),
    );
    final after = tester.state<ScrollableState>(scrollable).position.pixels;
    expect(after, greaterThan(before));
    expect(find.text('“晴天” · 3 个源 · 2 首'), findsOneWidget);
    expect(find.text('我的音乐'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发现页展示当前账号推荐歌单横向区块，点卡片进入公开歌单详情', (tester) async {
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = const <SearchPlaylist>[
        SearchPlaylist(
          source: MusicSource.qq,
          id: 'rec1',
          name: '深夜适合听的歌',
          cover: 'https://img.example.com/rec1.jpg',
          creator: '可颂电台',
          trackCount: 12,
          playCount: 34567,
        ),
        SearchPlaylist(
          source: MusicSource.qq,
          id: 'rec2',
          name: '通勤路上',
          trackCount: 20,
        ),
      ];
    await _pumpApp(tester, overrides: _recommendedOverrides(gateway));

    expect(find.text('推荐歌单'), findsOneWidget);
    expect(find.text('按你的口味挑的'), findsOneWidget);
    expect(find.text('刷新'), findsOneWidget);
    expect(find.text('深夜适合听的歌'), findsOneWidget);
    expect(find.text('通勤路上'), findsOneWidget);
    expect(find.text('可颂电台 · 12 首'), findsOneWidget);
    // 没有 creator 时回退到来源展示名。
    expect(find.text('QQ 音乐 · 20 首'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('recommended-playlists')),
      findsOneWidget,
    );
    expect(gateway.recommendedPlaylistSources, <String>['qq']);

    await tester.ensureVisible(find.text('深夜适合听的歌'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深夜适合听的歌'));
    await tester.pumpAndSettle();
    expect(find.text('QQ 音乐 · 公开歌单'), findsOneWidget);
    expect(find.text('深夜适合听的歌'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('网易云账号推荐歌单不显示刷新按钮', (tester) async {
    final gateway = FakeCloudGateway()
      ..supportedSources.add('netease')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = const <SearchPlaylist>[
        SearchPlaylist(
          source: MusicSource.netease,
          id: 'ne1',
          name: '今日推荐歌单',
          creator: '云音乐官方',
          trackCount: 30,
        ),
      ];
    await _pumpApp(
      tester,
      overrides: _recommendedOverrides(gateway, sourceId: 'netease'),
    );

    expect(find.text('推荐歌单'), findsOneWidget);
    expect(find.text('今日推荐歌单'), findsOneWidget);
    expect(find.text('刷新'), findsNothing);
    expect(find.bySemanticsLabel('刷新推荐歌单'), findsNothing);
    expect(gateway.recommendedPlaylistSources, <String>['netease']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏发现页推荐歌单以紧凑横向卡片展示且不溢出', (tester) async {
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = const <SearchPlaylist>[
        SearchPlaylist(
          source: MusicSource.qq,
          id: 'rec1',
          name: '深夜适合听的歌',
          cover: 'https://img.example.com/rec1.jpg',
          creator: '可颂电台',
          trackCount: 12,
        ),
      ];
    await _pumpApp(tester, overrides: _recommendedOverrides(gateway));
    tester.view.physicalSize = const Size(844 * 3, 390 * 3);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('land-recommended-playlists')),
      findsOneWidget,
    );
    expect(find.text('推荐歌单'), findsOneWidget);
    expect(find.text('深夜适合听的歌'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('推荐歌单冷启动直接显示同高骨架，不先留空再插入', (tester) async {
    final gate = Completer<void>();
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylistsGate = gate
      ..recommendedPlaylists = const <SearchPlaylist>[
        SearchPlaylist(
          source: MusicSource.qq,
          id: 'rec1',
          name: '深夜适合听的歌',
          creator: '可颂电台',
          trackCount: 12,
        ),
      ];
    await _pumpApp(
      tester,
      settle: false,
      overrides: _recommendedOverrides(gateway),
    );
    await tester.pump();

    expect(find.text('推荐歌单'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('recommended-playlists-skeleton')),
      findsOneWidget,
    );
    expect(find.text('刷新'), findsNothing);
    final skeletonHeight = tester
        .getSize(
          find.byKey(const ValueKey<String>('recommended-playlists-skeleton')),
        )
        .height;

    gate.complete();
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('recommended-playlists-skeleton')),
      findsNothing,
    );
    expect(find.text('深夜适合听的歌'), findsOneWidget);
    expect(find.text('刷新'), findsOneWidget);
    expect(
      tester
          .getSize(find.byKey(const ValueKey<String>('recommended-playlists')))
          .height,
      skeletonHeight,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('推荐歌单过期缓存先展示并自动刷新，副标题与更新中状态正确', (tester) async {
    final harness = _AppHarness();
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    final date =
        '${yesterday.year}-${yesterday.month.toString().padLeft(2, '0')}-${yesterday.day.toString().padLeft(2, '0')}';
    await harness.store.setString(
      recommendedPlaylistsCacheKeyFor('qq'),
      jsonEncode(<String, Object?>{
        'date': date,
        'userId': 'u-qq',
        'items': <Object?>[
          const SearchPlaylist(
            source: MusicSource.qq,
            id: 'old-rec',
            name: '昨天的推荐',
            creator: '可颂电台',
            trackCount: 8,
          ).toJson(),
        ],
      }),
    );
    final gate = Completer<void>();
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylistsGate = gate
      ..recommendedPlaylists = const <SearchPlaylist>[
        SearchPlaylist(
          source: MusicSource.qq,
          id: 'today-rec',
          name: '今天的推荐',
          creator: '可颂电台',
          trackCount: 12,
        ),
      ];
    await _pumpApp(
      tester,
      harness: harness,
      settle: false,
      overrides: _recommendedOverrides(gateway),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('昨天的推荐'), findsOneWidget);
    expect(find.text('上次的推荐 · 正在更新今日…'), findsOneWidget);
    expect(find.text('更新中'), findsOneWidget);
    expect(find.text('刷新'), findsNothing);
    expect(gateway.recommendedPlaylistCalls, 1);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('昨天的推荐'), findsNothing);
    expect(find.text('今天的推荐'), findsOneWidget);
    expect(find.text('按你的口味挑的'), findsOneWidget);
    expect(find.text('更新中'), findsNothing);
    expect(find.text('刷新'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('推荐歌单加载失败展示行内错误并可重试成功', (tester) async {
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..failRecommendedPlaylists = true
      ..recommendedPlaylists = const <SearchPlaylist>[
        SearchPlaylist(
          source: MusicSource.qq,
          id: 'rec1',
          name: '深夜适合听的歌',
          creator: '可颂电台',
          trackCount: 12,
        ),
      ];
    await _pumpApp(tester, overrides: _recommendedOverrides(gateway));

    expect(find.text('推荐歌单没拉到'), findsOneWidget);
    expect(find.text('网络开小差了，稍后再试试'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('recommended-playlists')),
      findsNothing,
    );

    gateway.failRecommendedPlaylists = false;
    await tester.ensureVisible(find.text('重试'));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(find.text('推荐歌单没拉到'), findsNothing);
    expect(find.text('深夜适合听的歌'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('recommended-playlists')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('旧账号插件未实现推荐歌单方法或返回空列表时整块隐藏', (tester) async {
    final unsupported = FakeCloudGateway()..supportedSources.add('qq');
    await _pumpApp(tester, overrides: _recommendedOverrides(unsupported));
    expect(find.text('推荐歌单'), findsNothing);
    expect(unsupported.recommendedPlaylistCalls, 0);
    expect(tester.takeException(), isNull);

    final empty = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = const <SearchPlaylist>[];
    await _pumpApp(tester, overrides: _recommendedOverrides(empty));
    expect(find.text('推荐歌单'), findsNothing);
    expect(empty.recommendedPlaylistCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('推荐歌单在 1.3 倍字体下卡片不溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = const <SearchPlaylist>[
        SearchPlaylist(
          source: MusicSource.qq,
          id: 'rec1',
          name: '深夜适合听的歌单标题比较长需要两行',
          creator: '可颂电台',
          trackCount: 12,
        ),
      ];
    await _pumpApp(tester, overrides: _recommendedOverrides(gateway));
    expect(find.text('推荐歌单'), findsOneWidget);
    expect(find.textContaining('深夜适合听的歌单标题'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('我的页展示本地音乐入口，点击进入本地音乐页', (tester) async {
    await _pumpApp(
      tester,
      overrides: [
        localMusicRepositoryProvider.overrideWithValue(
          _UnsupportedLocalMusicRepository(),
        ),
      ],
    );
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();

    final entry = find.byKey(const ValueKey<String>('local-music-entry'));
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    expect(entry, findsOneWidget);
    expect(find.text('本地音乐'), findsOneWidget);

    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('本地音乐'), findsWidgets);
    // 测试环境没有原生本地音乐通道：页面进入不支持态而不是报错崩溃。
    expect(find.text('当前设备暂不支持本地音乐'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}

class _UnsupportedLocalMusicRepository implements LocalMusicRepository {
  @override
  bool get supportsImport => false;

  @override
  Future<LocalMusicScanOutcome> scan() async {
    return const LocalMusicScanOutcome(
      status: LocalMusicScanStatus.unsupported,
      message: '当前平台暂不支持本地音乐',
    );
  }

  @override
  Future<LocalMusicScanOutcome?> importFiles() async => null;

  @override
  Future<void> openSettings() async {}

  @override
  bool get supportsFileManagement => false;

  @override
  bool get supportsSystemLibrary => false;

  @override
  Future<LocalLibraryAuthStatus> libraryAuthStatus() async =>
      LocalLibraryAuthStatus.unsupported;

  @override
  Future<LocalLibraryAuthStatus> requestLibraryAuthorization() async =>
      LocalLibraryAuthStatus.unsupported;

  @override
  Future<LocalMusicTrack> updateTags(
    LocalMusicTrack track, {
    required String title,
    String? artist,
    String? album,
  }) {
    throw const LocalMusicException('不支持改标签');
  }

  @override
  Future<LocalMusicTrack> renameFile(
    LocalMusicTrack track,
    String newFileName,
  ) {
    throw const LocalMusicException('不支持重命名');
  }

  @override
  Future<bool> deleteFile(LocalMusicTrack track) async => false;
}

/// 在 [start] 按下并横向拖 [dx]：每步间隔 [stepDuration]，用来控制甩动速度。
Future<void> _dragHorizontal(
  WidgetTester tester,
  Offset start,
  double dx, {
  int steps = 12,
  Duration stepDuration = const Duration(milliseconds: 16),
}) async {
  final gesture = await tester.startGesture(start);
  await tester.pump();
  var stamp = Duration.zero;
  for (var i = 0; i < steps; i++) {
    stamp += stepDuration;
    await gesture.moveBy(Offset(dx / steps, 0), timeStamp: stamp);
    await tester.pump(stepDuration);
  }
  stamp += stepDuration;
  await gesture.up(timeStamp: stamp);
  await tester.pumpAndSettle();
}
