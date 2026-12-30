import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/features/account/cloud_playlist_page.dart';
import 'package:kesong/features/account/daily_page.dart';
import 'package:kesong/features/account/fm_page.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/cache_page.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/library/recents_page.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/widgets/player_sheets.dart';
import 'package:kesong/features/plugins/ui/plugin_detail_page.dart';
import 'package:kesong/features/plugins/ui/plugins_page.dart';
import 'package:kesong/features/settings/diagnostics_page.dart';
import 'package:kesong/features/settings/disliked_page.dart';
import 'package:kesong/features/settings/open_source_page.dart';
import 'package:kesong/features/settings/settings_page.dart';
import 'package:kesong/features/update/update_controller.dart';
import 'package:kesong/core/widgets/kesong_page_header.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

void _setViewSize(WidgetTester tester, double width, double height) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, height * 2);
}

class _Harness {
  _Harness() : store = MemoryKeyValueStore(), engine = FakePlayerEngine() {
    clock = PlaybackClock(nowMicros: () => 0);
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        cacheNativeProvider.overrideWithValue(FakeCacheNative()),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(
            kugou: FakeKugouClient(),
            resolvers: const <CommunityResolver>[],
          ),
        ),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
        updateAutoCheckEnabledProvider.overrideWithValue(false),
        ...pluginAccountOverrides(loggedIn: false),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final FakePlayerEngine engine;
  late final PlaybackClock clock;
  late final ProviderContainer container;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    double width = 926,
    double height = 428,
  }) async {
    _setViewSize(tester, width, height);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: home,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  void cleanup(WidgetTester tester) {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      clock.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetViewPadding();
      tester.view.resetDevicePixelRatio();
    });
  }
}

void main() {
  group('横屏二级页：11 个页面走双栏骨架且不溢出', () {
    testWidgets('每日推荐/歌单/最近播放/猜你喜欢 在 926×428 与 844×390 都不溢出', (tester) async {
      final playlist = const CloudPlaylist(
        listid: 'p1',
        gid: 'g1',
        name: '测试歌单',
        count: 2,
      );
      final cases = <(String, Widget Function())>[
        ('daily', () => const DailyPage()),
        ('playlist', () => CloudPlaylistPage(playlist: playlist)),
        ('recents', () => const RecentsPage()),
        ('cache', () => const CachePage()),
        ('fm', () => const FmPage()),
      ];
      for (final (name, build) in cases) {
        for (final (w, h) in const <(double, double)>[(926, 428), (844, 390)]) {
          final harness = _Harness();
          harness.cleanup(tester);
          await harness.pump(tester, build(), width: w, height: h);
          expect(tester.takeException(), isNull, reason: '$name ${w}x$h');
          // 横屏下统一走双栏骨架，不再挂竖屏 KesongPageHeader。
          expect(
            find.byType(KesongPageHeader),
            findsNothing,
            reason: '$name ${w}x$h',
          );
        }
      }
    });

    testWidgets('设置/诊断/不喜欢/开源/插件/插件详情 在 926×428 不溢出', (tester) async {
      final cases = <(String, Widget Function())>[
        ('settings', () => const SettingsPage()),
        ('diagnostics', () => const DiagnosticsPage()),
        ('disliked', () => const DislikedPage()),
        ('open-source', () => const OpenSourcePage()),
        ('plugins', () => const PluginsPage()),
        ('plugin-detail', () => const PluginDetailPage(pluginId: 'missing')),
      ];
      for (final (name, build) in cases) {
        final harness = _Harness();
        harness.cleanup(tester);
        await harness.pump(tester, build());
        expect(tester.takeException(), isNull, reason: name);
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull, reason: '$name settle');
      }
    });

    testWidgets('设置页左列五个分类切换后右面板跟随，点开「外观」出现主题卡片', (tester) async {
      final harness = _Harness();
      harness.cleanup(tester);
      await harness.pump(tester, const SettingsPage());
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('settings-landscape-nav-appearance')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('settings-landscape-nav-appearance')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(find.text('外观'), findsWidgets);
      await tester.tap(
        find.byKey(const ValueKey('settings-landscape-nav-about')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('settings-website-row')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      // 播放分类里的音效副入口：显示当前预设与开关状态。
      await tester.tap(
        find.byKey(const ValueKey('settings-landscape-nav-playback')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey('settings-audio-effects-row')),
        findsOneWidget,
      );
      expect(find.text('原声 · 已关闭'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('竖屏 390×844 与平板横屏 1024×768 不会误套横屏二级页骨架', (tester) async {
      for (final (w, h) in const <(double, double)>[(390, 844), (1024, 768)]) {
        final harness = _Harness();
        harness.cleanup(tester);
        await harness.pump(tester, const SettingsPage(), width: w, height: h);
        expect(
          find.byKey(const ValueKey('settings-landscape-panel')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('settings-sticky-header')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('带真实数据时的横屏二级页与确认弹窗', () {
    testWidgets('最近播放有记录：左列接着听卡 + 右列紧凑列表，清空确认弹窗居中不超 420', (tester) async {
      final harness = _Harness();
      harness.cleanup(tester);
      final library = harness.container.read(
        libraryControllerProvider.notifier,
      );
      library.touchRecent(kTrackA);
      library.touchRecent(kTrackB);
      await harness.pump(tester, const RecentsPage());
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('recents-landscape-list')),
        findsOneWidget,
      );
      expect(find.text(kTrackA.title), findsWidgets);
      expect(
        find.byKey(const ValueKey('recents-landscape-track-1')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('recents-landscape-clear')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final dialog = find.byType(AlertDialog);
      expect(dialog, findsOneWidget);
      final rect = tester.getRect(
        find.descendant(of: dialog, matching: find.byType(Material)).first,
      );
      expect(rect.width, lessThanOrEqualTo(420));
      // 居中卡片：左右留白基本对称。
      final screenW =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect((rect.center.dx - screenW / 2).abs(), lessThan(2));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('不喜欢的歌有数据：右列紧凑行显示恢复推荐，点恢复后列表清空', (tester) async {
      final harness = _Harness();
      harness.cleanup(tester);
      await harness.container
          .read(dislikeControllerProvider.notifier)
          .dislike(kTrackA);
      await harness.pump(tester, const DislikedPage());
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('dislikes-landscape-list')),
        findsOneWidget,
      );
      expect(find.text('恢复推荐'), findsOneWidget);
      await tester.tap(find.text('恢复推荐'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      expect(find.text('恢复推荐'), findsNothing);
      expect(find.text('还没有不喜欢的歌'), findsWidgets);
    });

    testWidgets('设置页横屏逐个切五个分类在 844×390 小横屏也不溢出', (tester) async {
      final harness = _Harness();
      harness.cleanup(tester);
      await harness.pump(tester, const SettingsPage(), width: 844, height: 390);
      for (final name in <String>[
        'plugins',
        'appearance',
        'playback',
        'experience',
        'about',
      ]) {
        await tester.tap(
          find.byKey(ValueKey<String>('settings-landscape-nav-$name')),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: name);
      }
    });
  });

  group('弹层统一走 showKesongSheet', () {
    testWidgets('紧凑横屏弹出右侧抽屉，竖屏走底部弹层', (tester) async {
      final harness = _Harness();
      harness.cleanup(tester);
      await harness.pump(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showKesongSheet<void>(
                  context: context,
                  builder: (_) => const SizedBox(
                    height: 200,
                    child: Center(child: Text('弹层内容')),
                  ),
                ),
                child: const Text('打开弹层'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开弹层'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(
        find.byKey(const Key('kesong-sheet-landscape-drawer')),
        findsOneWidget,
      );
      expect(find.text('弹层内容'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 竖屏：收起后切到竖屏尺寸再开，不再出现横屏抽屉。
      await tester.tapAt(const Offset(20, 20));
      await tester.pump(const Duration(milliseconds: 450));
      _setViewSize(tester, 390, 844);
      await tester.pump();
      await tester.tap(find.text('打开弹层'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(
        find.byKey(const Key('kesong-sheet-landscape-drawer')),
        findsNothing,
      );
      expect(find.text('弹层内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
