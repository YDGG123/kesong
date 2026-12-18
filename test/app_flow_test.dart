import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/app.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/widgets/moe_mascot.dart';
import 'package:kesong/core/widgets/moe_skeleton.dart';
import 'package:kesong/features/player/data/kugou_client.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/player_page.dart';
import 'package:kesong/features/player/widgets/lyric_stage.dart';
import 'package:kesong/features/player/widgets/mini_player.dart';

import 'support/fakes.dart';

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
        kugouClientProvider.overrideWithValue(app.kugou),
        musicCatalogProvider.overrideWithValue(app.catalog),
        if (initialLoad != null)
          initialAppSettingsLoadProvider.overrideWithValue(initialLoad),
      ],
      child: const MoeApp(),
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

void main() {
  testWidgets('首页品牌头、搜索框与底部导航齐全', (tester) async {
    await _pumpApp(tester);

    expect(find.text('可颂'), findsOneWidget);
    expect(find.text('好歌趁热听'), findsOneWidget);
    expect(find.text('听点什么'), findsOneWidget);
    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('私人 FM'), findsOneWidget);
    expect(find.text('发现'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
    expect(find.byType(MiniPlayer), findsOneWidget);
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
    expect(find.text('登录酷狗'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('私人 FM'));
    await tester.pumpAndSettle();
    expect(find.text('登录酷狗'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();

    await tester.drag(find.text('每日推荐'), const Offset(-260, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('账号歌单'));
    await tester.pumpAndSettle();
    expect(find.text('我的音乐'), findsOneWidget);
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
        const SearchResult(tracks: <Track>[], total: 0);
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
      return const SearchResult(tracks: <Track>[kTrackA], total: 1);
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
        const SearchResult(tracks: <Track>[kQqTrackA, kQqTrackLive], total: 2);
    app.kuwo.onSearch = (keyword) async =>
        const SearchResult(tracks: <Track>[kKuwoTrackA], total: 1);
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

    app.qq.onSearch = (keyword) async =>
        const SearchResult(tracks: <Track>[kQqTrackA], total: 1);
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
    expect(find.text('酷狗 · 高品 · 无损不可用'), findsOneWidget);
    expect(app.engine.loads, hasLength(1));
    expect(app.engine.loads.single.title, '稻香');

    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(LyricStage), findsOneWidget);
    expect(find.text('上下拖动预览 · 点箭头跳转 · 轻点返回封面'), findsOneWidget);
    expect(find.text('校准'), findsOneWidget);

    await tester.tap(find.byTooltip('收起播放页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.byType(PlayerPage), findsNothing);
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(find.text('稻香'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换「我的」保留搜索页状态，设置页可切换深色主题并写入本地', (tester) async {
    final app = await _pumpApp(tester);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('还没登录'), findsOneWidget);

    await tester.tap(find.byTooltip('设置与外观').first);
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
      Theme.of(firstCtx).extension<MoeColors>()?.style,
      MoeThemeStyle.cream,
    );

    pending.complete(
      const AppSettings(
        themeStyle: MoeThemeStyle.jelly,
        themeMode: ThemeMode.dark,
      ),
    );
    await tester.pumpAndSettle();
    final ctx = tester.element(find.text('听点什么'));
    expect(Theme.of(ctx).extension<MoeColors>(), MoeColors.jellyDark);
    expect(Theme.of(ctx).brightness, Brightness.dark);
  });

  testWidgets('主题风格选择卡各自画出奶油烘焙与琉璃果冻的场景预览', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();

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
        .map((image) => (image.image as AssetImage).assetName)
        .toList();
    expect(
      jellyImages.every((name) => name.startsWith('assets/mascot/jelly/')),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页切换主题风格为琉璃果冻会立即换肤并写入本地', (tester) async {
    final app = await _pumpApp(tester);

    await tester.tap(find.byTooltip('设置与外观').first);
    await tester.pumpAndSettle();
    expect(find.text('主题风格'), findsOneWidget);

    await tester.tap(find.text('琉璃果冻'));
    await tester.pumpAndSettle();

    ThemeData currentTheme() => Theme.of(tester.element(find.text('设置与外观')));
    expect(currentTheme().extension<MoeColors>()?.style, MoeThemeStyle.jelly);
    expect(
      ProviderScope.containerOf(tester.element(find.text('设置与外观')))
          .read(appSettingsProvider)
          .themeStyle,
      MoeThemeStyle.jelly,
    );
    expect(app.store.values[kAppSettingsKey], contains('"themeStyle":"jelly"'));

    // 琉璃果冻再叠加浅色/深色，两套色板都能正确挂载。
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    expect(currentTheme().extension<MoeColors>(), MoeColors.jellyLight);

    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(currentTheme().brightness, Brightness.dark);
    expect(currentTheme().extension<MoeColors>(), MoeColors.jellyDark);

    // 切回奶油烘焙立即生效，深色保持不变。
    await tester.tap(find.text('奶油烘焙'));
    await tester.pumpAndSettle();
    expect(currentTheme().extension<MoeColors>(), MoeColors.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('发现页展示三只酥酥与引导语，琉璃果冻换成问候式品牌头', (tester) async {
    await _pumpApp(tester);
    expect(find.byType(MoeMascot), findsNWidgets(3));
    expect(find.text('想听什么就点一下搜索，酥酥帮你找～'), findsOneWidget);
    expect(find.text('想听点什么？'), findsNothing);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('琉璃果冻'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    expect(find.text('想听点什么？'), findsOneWidget);
    expect(find.text('可颂 · 耳朵的小面包房'), findsOneWidget);
    expect(find.byType(MoeMascot), findsNWidgets(3));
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

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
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

  testWidgets('触感与减弱动效开关生效并持久于本次会话', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();

    final switches = find.byType(Switch);
    expect(switches, findsNWidgets(2));

    await tester.tap(switches.at(0));
    await tester.pumpAndSettle();
    await tester.tap(switches.at(1));
    await tester.pumpAndSettle();

    final ctx = tester.element(find.text('设置与外观'));
    final settings = ProviderScope.containerOf(ctx).read(appSettingsProvider);
    expect(settings.hapticsEnabled, isFalse);
    expect(settings.reduceMotion, isTrue);
  });

  testWidgets('设置页不暴露开发者入口，第三方组件许可收在页脚', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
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

  testWidgets('设计系统预览页仍可通过内部路由打开且没有布局溢出', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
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
    expect(find.byType(MoeSkeleton), findsWidgets);

    await tester.scrollUntilVisible(
      find.text('空状态'),
      300,
      scrollable: scrollable,
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('这里还没有内容'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('返回按钮从设置页回到上一页', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
    expect(find.text('设置与外观'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('好歌趁热听'), findsOneWidget);
  });

  testWidgets('设置页切换音质偏好会立即落盘并切换说明文案', (tester) async {
    final app = await _pumpApp(tester);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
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
}
