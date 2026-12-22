import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_bottom_nav.dart';
import '../player/widgets/mini_player.dart';
import '../plugins/manager/plugin_update_notice.dart';
import '../update/update_controller.dart';

/// 底部双 Tab 壳层（发现 / 我的），用 StatefulShellRoute 保留各自页面状态。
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
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    Widget buildContent({required bool showChrome}) {
      return Stack(
        fit: StackFit.expand,
        children: <Widget>[
          navigationShell,
          if (showChrome)
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomInset + 64 + 18,
              child: const MiniPlayer(),
            ),
          if (showChrome)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: KesongBottomNav(
                currentIndex: navigationShell.currentIndex,
                items: <KesongNavItem>[
                  const KesongNavItem(
                    label: '发现',
                    icon: Icons.explore_outlined,
                    activeIcon: Icons.explore_rounded,
                  ),
                  KesongNavItem(
                    label: '我的',
                    icon: Icons.favorite_border_rounded,
                    activeIcon: Icons.favorite_rounded,
                    showBadge: hasUpdateNotice || hasPluginUpdateNotice,
                  ),
                ],
                onSelect: (index) => navigationShell.goBranch(
                  index,
                  initialLocation: index == navigationShell.currentIndex,
                ),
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
