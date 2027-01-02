import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_bottom_nav.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../player/widgets/mini_player.dart';
import '../announcement/announcement_controller.dart';
import '../plugins/manager/plugin_update_notice.dart';
import '../update/update_controller.dart';

/// 底部壳层：默认双 Tab（发现 / 我的），开启「底栏显示本地音乐」后为三 Tab
class AppShell extends ConsumerStatefulWidget {
  const AppShell({
    super.key,
    required this.navigationShell,
    this.shellPopupCount,
  });

  final StatefulNavigationShell navigationShell;

  /// Tab 分支里打开中的弹层路由数量；大于 0 时隐藏迷你播放条。
  final ValueListenable<int>? shellPopupCount;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  Timer? _startupCheckTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(ref.read(announcementControllerProvider.notifier).bootstrap());
    unawaited(
      ref.read(pluginUpdateNoticeControllerProvider.notifier).bootstrap(),
    );
    _scheduleStartupCheck();
  }

  void _scheduleStartupCheck() {
    if (!ref.read(updateAutoCheckEnabledProvider)) return;
    final delay = ref.read(updateAutoCheckDelayProvider);
    _startupCheckTimer?.cancel();
    _startupCheckTimer = Timer(delay, () {
      if (!mounted) return;
      unawaited(
        ref
            .read(updateControllerProvider.notifier)
            .autoCheckIfDue(coldStart: true),
      );
      unawaited(
        ref
            .read(pluginUpdateNoticeControllerProvider.notifier)
            .autoCheckIfDue(coldStart: true),
      );
      unawaited(
        ref
            .read(announcementControllerProvider.notifier)
            .autoCheckIfDue(coldStart: true),
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    if (!ref.read(updateAutoCheckEnabledProvider)) return;
    unawaited(ref.read(updateControllerProvider.notifier).autoCheckIfDue());
    unawaited(
      ref.read(pluginUpdateNoticeControllerProvider.notifier).autoCheckIfDue(),
    );
    unawaited(
      ref.read(announcementControllerProvider.notifier).autoCheckIfDue(),
    );
  }

  @override
  void dispose() {
    _startupCheckTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final navigationShell = widget.navigationShell;
    final hasUpdateNotice = ref.watch(
      updateControllerProvider.select((state) => state.hasUpdateNotice),
    );
    final hasPluginUpdateNotice = ref.watch(
      pluginUpdateNoticeProvider.select((updates) => updates.isNotEmpty),
    );
    final hasAnnouncementUnread = ref.watch(
      announcementControllerProvider.select((state) => state.hasUnread),
    );
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final compactLandscape = kesongIsCompactLandscape(context);
    final showLocalMusicTab = ref.watch(
      appSettingsProvider.select((settings) => settings.bottomNavLocalMusic),
    );
    final miniPlayerCollapsed = ref.watch(
      appSettingsProvider.select((settings) => settings.miniPlayerCollapsed),
    );
    final navItems = <KesongNavItem>[
      const KesongNavItem(
        label: '发现',
        icon: Icons.explore_outlined,
        activeIcon: Icons.explore_rounded,
      ),
      if (showLocalMusicTab)
        const KesongNavItem(
          label: '本地',
          icon: Icons.library_music_outlined,
          activeIcon: Icons.library_music_rounded,
        ),
      KesongNavItem(
        label: '我的',
        icon: Icons.favorite_border_rounded,
        activeIcon: Icons.favorite_rounded,
        showBadge:
            hasUpdateNotice || hasPluginUpdateNotice || hasAnnouncementUnread,
      ),
    ];
    void selectBranch(int index) => navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );

    Widget buildContent({required bool showChrome}) {
      if (compactLandscape) {
        // 手机横屏画板 05B-01：左侧通高 Rail + 右侧主内容让位 + 底部固定停靠 Dock。
        final railLeft = kesongLandscapeRailLeft(context);
        final contentLeft = kesongLandscapeContentLeft(context);
        final contentRight = kesongLandscapeContentRight(context);
        final dockBottom = kesongLandscapeDockBottom(context);
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(
                math.max(0.0, contentLeft - KesongGutter.page),
                0,
                math.max(0.0, contentRight - KesongGutter.page),
                0,
              ),
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: MediaQuery.paddingOf(context)
                      .copyWith(left: 0, right: 0),
                  viewPadding: MediaQuery.viewPaddingOf(context)
                      .copyWith(left: 0, right: 0),
                ),
                child: navigationShell,
              ),
            ),
            Positioned(
              left: railLeft,
              top: 14,
              bottom: 14,
              child: KesongLandscapeRail(
                currentIndex: navigationShell.currentIndex,
                items: navItems,
                onSelect: selectBranch,
              ),
            ),
            if (showChrome)
              Positioned(
                left: contentLeft,
                right: contentRight,
                bottom: dockBottom,
                child: const LandscapeDockMiniPlayer(),
              ),
          ],
        );
      }
      return Stack(
        fit: StackFit.expand,
        children: <Widget>[
          navigationShell,
          if (showChrome)
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomInset + 64 + (miniPlayerCollapsed ? 12 : 18),
              child: const MiniPlayer(),
            ),
          if (showChrome)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: KesongBottomNav(
                currentIndex: navigationShell.currentIndex,
                items: navItems,
                onSelect: selectBranch,
              ),
            ),
        ],
      );
    }

    final popupCount = widget.shellPopupCount;
    return Scaffold(
      body: KesongBackground(
        child: popupCount == null
            ? buildContent(showChrome: true)
            : ValueListenableBuilder<int>(
                valueListenable: popupCount,
                builder: (context, count, _) =>
                    buildContent(showChrome: count == 0),
              ),
      ),
    );
  }
}
