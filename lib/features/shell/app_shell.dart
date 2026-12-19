import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/moe_background.dart';
import '../../core/widgets/moe_bottom_nav.dart';
import '../player/widgets/mini_player.dart';
import '../update/update_controller.dart';

/// 底部双 Tab 壳层（发现 / 我的），用 StatefulShellRoute 保留各自页面状态。
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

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
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    if (!ref.read(updateAutoCheckEnabledProvider)) return;
    unawaited(ref.read(updateControllerProvider.notifier).autoCheckIfDue());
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
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      body: MoeBackground(
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            navigationShell,
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomInset + 64 + 18,
              child: const MiniPlayer(),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: MoeBottomNav(
                currentIndex: navigationShell.currentIndex,
                items: <MoeNavItem>[
                  const MoeNavItem(
                    label: '发现',
                    icon: Icons.explore_outlined,
                    activeIcon: Icons.explore_rounded,
                  ),
                  MoeNavItem(
                    label: '我的',
                    icon: Icons.favorite_border_rounded,
                    activeIcon: Icons.favorite_rounded,
                    showBadge: hasUpdateNotice,
                  ),
                ],
                onSelect: (index) => navigationShell.goBranch(
                  index,
                  initialLocation: index == navigationShell.currentIndex,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
