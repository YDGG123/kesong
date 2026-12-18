import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/moe_background.dart';
import '../../core/widgets/moe_bottom_nav.dart';
import '../player/widgets/mini_player.dart';

/// 底部双 Tab 壳层（发现 / 我的）。
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
                items: const <MoeNavItem>[
                  MoeNavItem(
                    label: '发现',
                    icon: Icons.explore_outlined,
                    activeIcon: Icons.explore_rounded,
                  ),
                  MoeNavItem(
                    label: '我的',
                    icon: Icons.favorite_border_rounded,
                    activeIcon: Icons.favorite_rounded,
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
