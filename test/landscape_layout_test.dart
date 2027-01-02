import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/app.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/widgets/kesong_bottom_nav.dart';
import 'package:kesong/core/widgets/kesong_responsive.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/cache_page.dart';
import 'package:kesong/features/library/recents_page.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/poster_share.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/settings/disliked_page.dart';
import 'package:kesong/features/player/models/lyric.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/player_page.dart';
import 'package:kesong/features/player/widgets/lyric_poster_sheet.dart';
import 'package:kesong/features/player/widgets/lyric_stage.dart';
import 'package:kesong/features/player/widgets/track_actions_sheet.dart';
import 'package:kesong/features/update/update_controller.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

void _setViewSize(
  WidgetTester tester,
  double width,
  double height, {
  double dpr = 2,
}) {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = Size(width * dpr, height * dpr);
}

class _PlayerHarness {
  _PlayerHarness({void Function(FakeKugouClient client)? configure})
    : store = MemoryKeyValueStore(),
      engine = FakePlayerEngine(),
      kugou = FakeKugouClient() {
    configure?.call(kugou);
    clock = PlaybackClock(nowMicros: () => now);
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        cacheNativeProvider.overrideWithValue(FakeCacheNative()),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(
            kugou: kugou,
            resolvers: const <CommunityResolver>[],
          ),
        ),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
        ...pluginAccountOverrides(loggedIn: false),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final FakePlayerEngine engine;
  final FakeKugouClient kugou;
  late final PlaybackClock clock;
  late final ProviderContainer container;
  int now = 0;

  PlayerController get controller =>
      container.read(playerControllerProvider.notifier);
  PlayerState get state => container.read(playerControllerProvider);

  Future<void> pumpPlayer(
    WidgetTester tester, {
    double width = 844,
    double height = 390,
    bool autoplay = true,
    List<Track>? queue,
  }) async {
    _setViewSize(tester, width, height);
    controller;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    if (autoplay) {
      await controller.playTrack(
        kTrackA,
        queue: queue ?? <Track>[kTrackA, kTrackB],
        index: 0,
      );
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: const PlayerPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
  }

  void cleanup(WidgetTester tester) {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      clock.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }
}

class _FakePosterShare implements PosterShareService {
  @override
  Future<void> saveImage(Uint8List bytes, {required String name}) async {}

  @override
  Future<void> shareImage(Uint8List bytes, {required String name}) async {}
}

void main() {
  group('横屏判定与几何工具', () {
    testWidgets('手机矮横屏命中紧凑横屏，平板横屏与竖屏及 600pt 边界不命中', (tester) async {
      final results = <Size, bool>{};
      for (final size in <Size>[
        Size(926, 428),
        Size(844, 390),
        Size(568, 320),
        Size(600, 599),
        Size(1024, 768),
        Size(600, 600),
        Size(390, 844),
      ]) {
        late bool compact;
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: size),
            child: Builder(
              builder: (context) {
                compact = kesongIsCompactLandscape(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        results[size] = compact;
      }
      expect(results[const Size(926, 428)], isTrue);
      expect(results[const Size(844, 390)], isTrue);
      expect(results[const Size(568, 320)], isTrue);
      expect(results[const Size(600, 599)], isTrue);
      expect(results[const Size(1024, 768)], isFalse);
      expect(results[const Size(600, 600)], isFalse);
      expect(results[const Size(390, 844)], isFalse);
    });

    testWidgets('刘海/灵动岛安全区下 Rail 避开左侧刘海，Dock 底部留白不压 home 手势条', (tester) async {
      late double railLeftNotch;
      late double contentLeftNotch;
      late double clearanceNotch;
      late double railLeftPlain;
      late double clearancePlain;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(926, 428),
            padding: EdgeInsets.only(left: 59, right: 59, bottom: 21),
            viewPadding: EdgeInsets.only(left: 59, right: 59, bottom: 21),
          ),
          child: Builder(
            builder: (context) {
              railLeftNotch = kesongLandscapeRailLeft(context);
              contentLeftNotch = kesongLandscapeContentLeft(context);
              clearanceNotch = kesongShellBottomClearance(
                context,
                hasPlayer: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(844, 390)),
          child: Builder(
            builder: (context) {
              railLeftPlain = kesongLandscapeRailLeft(context);
              clearancePlain = kesongShellBottomClearance(
                context,
                hasPlayer: false,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(railLeftNotch, 59);
      expect(contentLeftNotch, 59 + kKesongLandscapeRailWidth + KesongSpace.lg);
      expect(
        clearanceNotch,
        closeTo(kKesongLandscapeDockHeight + 21 * 0.56 + KesongSpace.md, 0.001),
      );
      expect(railLeftPlain, 20);
      expect(clearancePlain, kKesongLandscapeDockHeight + 12 + KesongSpace.md);
    });
  });

  group('壳层横屏通高 Rail 与停靠 Dock', () {
    Future<void> pumpAppAt(
      WidgetTester tester,
      double w,
      double h, {
      FakeViewPadding viewPadding = const FakeViewPadding(),
      Future<void> Function(MemoryKeyValueStore store)? seed,
    }) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = Size(w * 2, h * 2);
      tester.view.padding = viewPadding;
      tester.view.viewPadding = viewPadding;
      final store = MemoryKeyValueStore();
      if (seed != null) await seed(store);
      final kugou = FakeKugouClient();
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            keyValueStoreProvider.overrideWithValue(store),
            cacheNativeProvider.overrideWithValue(FakeCacheNative()),
            playerEngineProvider.overrideWithValue(FakePlayerEngine()),
            musicCatalogProvider.overrideWithValue(
              buildTestCatalog(kugou: kugou),
            ),
            sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
            updateAutoCheckEnabledProvider.overrideWithValue(false),
            ...pluginAccountOverrides(loggedIn: false),
          ],
          child: const KesongApp(),
        ),
      );
      await tester.pumpAndSettle();
    }

    tearDown(() {});

    testWidgets('926x428 显示左通高 Rail 隐藏底栏，切 Tab 与切回竖屏正常', (tester) async {
      await pumpAppAt(tester, 926, 428);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPadding();
        tester.view.resetViewPadding();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      expect(find.byType(KesongBottomNav), findsNothing);
      expect(find.byType(KesongLandscapeRail), findsOneWidget);
      final railRect = tester.getRect(find.byType(KesongLandscapeRail));
      expect(railRect.left, greaterThanOrEqualTo(19));
      expect(railRect.width, kKesongLandscapeRailWidth);
      // 未播放时停靠 Dock 收起，不占位。
      expect(find.byKey(const Key('shell-landscape-dock')), findsNothing);
      expect(tester.takeException(), isNull);

      // Rail 内点「我的」切到账号页，右上角三入口保留。
      await tester.tap(
        find.descendant(
          of: find.byType(KesongLandscapeRail),
          matching: find.text('我的'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library-plugins-entry')), findsOneWidget);
      expect(find.byKey(const Key('library-downloads-entry')), findsOneWidget);
      expect(find.byKey(const Key('land-quick-liked')), findsOneWidget);
      expect(find.byKey(const Key('land-quick-recents')), findsOneWidget);
      expect(find.byKey(const Key('land-quick-cache')), findsOneWidget);
      expect(find.byKey(const Key('land-quick-dislikes')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(
        find.descendant(
          of: find.byType(KesongLandscapeRail),
          matching: find.text('发现'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('land-bento-grid')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 转回竖屏恢复底部胶囊导航。
      _setViewSize(tester, 390, 844);
      await tester.pumpAndSettle();
      expect(find.byType(KesongLandscapeRail), findsNothing);
      expect(find.byType(KesongBottomNav), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('926x428 刘海 59pt 安全区：Rail 避开刘海且播放时 Dock 停靠在内容列底部不压 Rail', (
      tester,
    ) async {
      await pumpAppAt(
        tester,
        926,
        428,
        viewPadding: const FakeViewPadding(left: 118, right: 118, bottom: 42),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPadding();
        tester.view.resetViewPadding();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final railRect = tester.getRect(find.byType(KesongLandscapeRail));
      expect(railRect.left, greaterThanOrEqualTo(59));

      // 触发一次播放，验证停靠 Dock 出现且不压左侧 Rail、不越过底部 home indicator。
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KesongLandscapeRail)),
      );
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(kTrackA, queue: <Track>[kTrackA, kTrackB], index: 0);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const Key('shell-landscape-dock')), findsOneWidget);
      final dockRect = tester.getRect(
        find.byKey(const Key('shell-landscape-dock')),
      );
      expect(dockRect.left, greaterThanOrEqualTo(railRect.right + 12));
      expect(dockRect.bottom, lessThanOrEqualTo(428 - 10));
      expect(tester.takeException(), isNull);
    });

    testWidgets('926x428 横屏 Dock 可收起为右下 66pt 唱片，再点唱片展开', (tester) async {
      await pumpAppAt(tester, 926, 428);
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KesongLandscapeRail)),
      );
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(kTrackA, queue: <Track>[kTrackA, kTrackB], index: 0);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const Key('shell-landscape-dock')), findsOneWidget);
      expect(find.bySemanticsLabel('收起迷你播放条'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('收起迷你播放条'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('shell-landscape-dock')), findsNothing);
      expect(
        find.byKey(const Key('shell-landscape-collapsed')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('landscape-mini-disc')), findsOneWidget);
      expect(find.bySemanticsLabel('播放队列'), findsNothing);
      expect(find.bySemanticsLabel('展开迷你播放条，当前歌曲 稻香'), findsOneWidget);
      final discRect = tester.getRect(
        find.byKey(const Key('landscape-mini-disc')),
      );
      expect(discRect.width, closeTo(66, 0.01));
      expect(discRect.height, closeTo(66, 0.01));
      expect(discRect.right, closeTo(926 - 22, 1.5));
      expect(discRect.bottom, closeTo(428 - 12, 1.5));
      expect(container.read(appSettingsProvider).miniPlayerCollapsed, isTrue);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('landscape-mini-disc')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('shell-landscape-dock')), findsOneWidget);
      expect(find.byKey(const Key('landscape-mini-disc')), findsNothing);
      expect(container.read(appSettingsProvider).miniPlayerCollapsed, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('568x320 超小横屏播放时 Dock 收起按钮与收起唱片不溢出', (tester) async {
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });
      await pumpAppAt(tester, 568, 320);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(KesongLandscapeRail)),
      );
      await container
          .read(playerControllerProvider.notifier)
          .playTrack(kTrackA, queue: <Track>[kTrackA, kTrackB], index: 0);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const Key('shell-landscape-dock')), findsOneWidget);
      expect(find.bySemanticsLabel('收起迷你播放条'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.bySemanticsLabel('收起迷你播放条'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('landscape-mini-disc')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('640x320 与 568x320 超小横屏壳层无布局溢出', (tester) async {
      for (final size in <Size>[Size(640, 320), Size(568, 320)]) {
        await pumpAppAt(tester, size.width, size.height);
        expect(find.byType(KesongLandscapeRail), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('926x428 与 568x320 我的页横屏快捷入口与账号区无溢出', (tester) async {
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });

      for (final size in <Size>[const Size(926, 428), const Size(568, 320)]) {
        await pumpAppAt(tester, size.width, size.height);
        final mineTab = find.descendant(
          of: find.byType(KesongLandscapeRail),
          matching: find.text('我的'),
        );
        expect(mineTab, findsOneWidget);
        await tester.tap(mineTab);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('library-landscape-list')), findsOneWidget);
        expect(find.byKey(const Key('land-quick-liked')), findsOneWidget);
        expect(find.byKey(const Key('land-quick-recents')), findsOneWidget);
        expect(find.byKey(const Key('land-quick-cache')), findsOneWidget);
        expect(find.byKey(const Key('land-quick-dislikes')), findsOneWidget);
        expect(
          find.byKey(const Key('library-downloads-entry')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('library-plugins-entry')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      }
    });

    testWidgets('926x428 我的页横屏点击离线缓存与最近播放快捷卡走真实路由', (tester) async {
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });
      await pumpAppAt(tester, 926, 428);
      await tester.tap(
        find.descendant(
          of: find.byType(KesongLandscapeRail),
          matching: find.text('我的'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('land-quick-cache')));
      await tester.tap(find.byKey(const Key('land-quick-cache')));
      await tester.pumpAndSettle();
      expect(find.byType(CachePage), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 返回我的页再进最近播放。
      final ctx = tester.element(find.byType(CachePage));
      Navigator.of(ctx).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library-landscape-list')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('land-quick-recents')));
      await tester.tap(find.byKey(const Key('land-quick-recents')));
      await tester.pumpAndSettle();
      expect(find.byType(RecentsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('926x428 我的页横屏新增不喜欢的歌第四张入口卡：同行排列、显示本机数量并进入管理页', (tester) async {
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });
      await pumpAppAt(
        tester,
        926,
        428,
        seed: (store) async {
          await store.setString(
            kDislikeStoreKey,
            '{"items":[{"src":"kugou","ref":"","title":"夜曲","artist":"周杰伦","at":1,"m":"","synced":false}]}',
          );
        },
      );
      await tester.tap(
        find.descendant(
          of: find.byType(KesongLandscapeRail),
          matching: find.text('我的'),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('land-quick-dislikes'));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('不喜欢的歌')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('仅本机 1 首')),
        findsOneWidget,
      );
      final likedRect = tester.getRect(
        find.byKey(const Key('land-quick-liked')),
      );
      final dislikeRect = tester.getRect(card);
      expect(dislikeRect.center.dy, closeTo(likedRect.center.dy, 1));
      expect(dislikeRect.left, greaterThan(likedRect.left));
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.byType(DislikedPage), findsOneWidget);
      expect(find.text('夜曲'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('播放页横屏控制台双态与边界尺寸', () {
    testWidgets('926x428 封面态显示玻璃控制台卡与聚拢五钮，倍速弹层走右侧抽屉可关闭', (tester) async {
      final h = _PlayerHarness();
      h.cleanup(tester);
      await h.pumpPlayer(tester, width: 926, height: 428);

      expect(find.byKey(const Key('player-landscape-layout')), findsOneWidget);
      expect(find.text('稻香'), findsOneWidget);
      expect(find.bySemanticsLabel('暂停'), findsOneWidget);
      expect(find.bySemanticsLabel('不喜欢'), findsOneWidget);
      expect(find.text('喜欢'), findsOneWidget);
      expect(find.text('加入歌单'), findsOneWidget);
      expect(find.text('音效'), findsOneWidget);
      expect(find.text('更多'), findsOneWidget);
      expect(find.text('定时'), findsNothing);
      expect(find.text('1.0x'), findsNothing);
      expect(tester.takeException(), isNull);

      // 点主控暂停按钮切换暂停状态。
      await tester.tap(find.bySemanticsLabel('暂停'));
      await tester.pump(const Duration(milliseconds: 60));
      expect(h.state.status, PlaybackStatus.paused);
      expect(tester.takeException(), isNull);

      // 点「更多」先弹右侧抽屉，睡眠定时与倍速各一行；再点倍速进二级抽屉选 1.25x。
      await tester.tap(find.text('更多'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final drawerFinder = find.byKey(
        const Key('kesong-sheet-landscape-drawer'),
      );
      expect(drawerFinder, findsOneWidget);
      final drawerRect = tester.getRect(drawerFinder);
      expect(drawerRect.width, closeTo(kesongLandscapeDrawerWidth(926), 0.5));
      expect(drawerRect.right, lessThanOrEqualTo(926));
      expect(drawerRect.bottom, lessThanOrEqualTo(428));
      expect(
        find.byKey(const Key('kesong-sheet-landscape-frame')),
        findsNothing,
      );
      expect(find.text('睡眠定时'), findsOneWidget);
      expect(find.text('播放倍速'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('player-more-speed-row')),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('播放倍速'), findsOneWidget);
      await tester.tap(find.text('1.25x'));
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(h.state.speed, closeTo(1.25, 0.001));
      expect(drawerFinder, findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final size in <(double, double)>[(844, 390), (740, 360), (568, 320)]) {
      testWidgets(
        '${size.$1.toInt()}x${size.$2.toInt()} 封面态与歌词态均无溢出，歌词态可直接切歌并切回封面',
        (tester) async {
          final h = _PlayerHarness();
          h.cleanup(tester);
          await h.pumpPlayer(
            tester,
            width: size.$1,
            height: size.$2,
            queue: <Track>[kTrackA, kTrackB],
          );

          expect(
            find.byKey(const Key('player-landscape-layout')),
            findsOneWidget,
          );
          expect(find.bySemanticsLabel('暂停'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 进入歌词态。
          await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词').first);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(LyricStage), findsOneWidget);
          expect(find.text('封面'), findsOneWidget);
          expect(find.text('校准'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 看歌词时不退回封面，直接点下一首切歌：仍在歌词态且当前曲目变为第二首。
          final queueBefore = h.state.index;
          await tester.tap(find.bySemanticsLabel('下一首').first);
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 60));
          }
          expect(h.state.index, isNot(queueBefore));
          expect(find.byType(LyricStage), findsOneWidget);
          expect(tester.takeException(), isNull);

          // 歌词态必须是「左歌词 + 右控制台」：歌词舞台整体位于主播放控制钮左侧。
          final lyricRect = tester.getRect(find.byType(LyricStage));
          final playControlRect = tester.getRect(
            find.bySemanticsLabel(RegExp(r'^(暂停|播放)$')).first,
          );
          expect(lyricRect.center.dx, lessThan(playControlRect.center.dx));

          // 点歌词面板「封面」chip 切回封面控制台。
          await tester.tap(find.text('封面'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(LyricStage), findsNothing);
          expect(find.text('加入歌单'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('926x428 歌词态左歌词右完整控制台卡，直接切模式与倍速均不退出歌词', (tester) async {
      final h = _PlayerHarness();
      h.cleanup(tester);
      await h.pumpPlayer(tester, width: 926, height: 428);

      await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(LyricStage), findsOneWidget);
      // 宽屏下右卡与封面态同为完整控制台（含加入歌单/音效/更多工具胶囊）。
      expect(find.text('加入歌单'), findsOneWidget);
      expect(find.text('音效'), findsOneWidget);
      expect(find.text('更多'), findsOneWidget);
      final lyricRect = tester.getRect(find.byType(LyricStage));
      final consoleRect = tester.getRect(find.text('加入歌单'));
      expect(lyricRect.center.dx, lessThan(consoleRect.center.dx));
      expect(tester.takeException(), isNull);

      // 右卡点「更多」→「播放倍速」弹右侧抽屉，选中后歌词态保持。
      await tester.tap(find.text('更多'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.byKey(const Key('kesong-sheet-landscape-drawer')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('player-more-speed-row')),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.text('1.25x'));
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(h.state.speed, closeTo(1.25, 0.001));
      expect(find.byType(LyricStage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('同一播放页从竖屏 390x844 转到横屏 568x320 再转回竖屏无异常', (tester) async {
      final h = _PlayerHarness();
      h.cleanup(tester);
      await h.pumpPlayer(tester, width: 390, height: 844);
      expect(find.byKey(const Key('player-landscape-layout')), findsNothing);

      _setViewSize(tester, 568, 320);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.byKey(const Key('player-landscape-layout')), findsOneWidget);
      expect(tester.takeException(), isNull);

      _setViewSize(tester, 390, 844);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.byKey(const Key('player-landscape-layout')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('568x320 歌曲操作弹层走右侧抽屉（宽≤394），可滚动点击底部选项并点遮罩关闭', (tester) async {
      final h = _PlayerHarness();
      h.cleanup(tester);
      await h.pumpPlayer(tester, width: 568, height: 320);

      // 用 PlayerPage 内部的真实「队列」按钮打开播放队列右侧抽屉。
      await tester.tap(find.bySemanticsLabel(RegExp(r'^播放队列（\d+ 首）$')).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final queueDrawer = find.byKey(
        const Key('kesong-sheet-landscape-drawer'),
      );
      expect(queueDrawer, findsOneWidget);
      final qr = tester.getRect(queueDrawer);
      expect(qr.width, lessThanOrEqualTo(394.5));
      expect(qr.left, greaterThanOrEqualTo(150));
      expect(qr.bottom, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);

      // 点击左侧遮罩区关闭抽屉。
      await tester.tapAt(const Offset(40, 160));
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(queueDrawer, findsNothing);
      expect(tester.takeException(), isNull);

      // 播放页主体重建回独立 host，验证歌曲更多弹层在抽屉内滚动到底并点选。
      late BuildContext host;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: h.container,
          child: MaterialApp(
            theme: kesongLightTheme,
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  host = context;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      var removed = false;
      unawaited(
        showTrackActionsSheet(host, kTrackA, onRemove: () => removed = true),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final drawerFinder = find.byKey(
        const Key('kesong-sheet-landscape-drawer'),
      );
      expect(drawerFinder, findsOneWidget);
      expect(tester.getRect(drawerFinder).width, lessThanOrEqualTo(394.5));
      expect(tester.takeException(), isNull);

      final sheetList = find.descendant(
        of: drawerFinder,
        matching: find.byType(ListView),
      );
      expect(sheetList, findsWidgets);
      for (var i = 0; i < 5 && find.text('从队列移除').evaluate().isEmpty; i++) {
        await tester.drag(sheetList.last, const Offset(0, -140));
        await tester.pump(const Duration(milliseconds: 200));
      }
      final removeFinder = find.text('从队列移除');
      expect(removeFinder, findsOneWidget);
      expect(tester.getBottomLeft(removeFinder).dy, lessThanOrEqualTo(320));
      await tester.tap(removeFinder);
      await tester.pumpAndSettle();
      expect(removed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('歌词海报宽幅弹层不套窄抽屉：居中展示且预览与保存可用', (tester) async {
      _setViewSize(tester, 844, 390);
      final container = ProviderContainer(
        overrides: [
          posterShareServiceProvider.overrideWithValue(_FakePosterShare()),
          posterExporterProvider.overrideWith(
            (ref) =>
                (key) async => Uint8List.fromList(<int>[1, 2, 3]),
          ),
        ],
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      late BuildContext host;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: kesongLightTheme,
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  host = context;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      unawaited(
        showLyricPosterSheet(
          host,
          track: kTrackA,
          lyric: const LyricDocument(
            lines: <LyricLine>[
              LyricLine(time: 0, end: 6, text: '还记得你说家是唯一的城堡'),
              LyricLine(time: 6, end: 12, text: '随着稻香河流继续奔跑'),
            ],
            wordLevel: false,
          ),
          initialIndex: 0,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final frame = find.byKey(const Key('kesong-sheet-landscape-frame'));
      expect(frame, findsOneWidget);
      expect(
        find.byKey(const Key('kesong-sheet-landscape-drawer')),
        findsNothing,
      );
      final rect = tester.getRect(frame);
      expect(rect.width, lessThanOrEqualTo(681));
      expect(rect.height, lessThanOrEqualTo(390));
      expect(tester.takeException(), isNull);
    });
  });
}
