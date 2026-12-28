import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../haptics.dart';
import 'kesong_mascot.dart';
import 'kesong_logo_mark.dart';
import 'kesong_pressable.dart';
import 'kesong_responsive.dart';

class KesongNavItem {
  const KesongNavItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
    this.showBadge = false,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;

  /// 图标右上角的轻量提示点（例如有新版本可更新）。
  final bool showBadge;
}

/// 底部悬浮胶囊导航：毛玻璃底、选中项有暖色胶囊与图标切换。
class KesongBottomNav extends StatelessWidget {
  const KesongBottomNav({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onSelect,
  });

  final List<KesongNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        KesongSpace.md,
        0,
        KesongSpace.md,
        bottomInset > 0 ? bottomInset : KesongSpace.xs,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KesongRadius.xxl),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            height: 64,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: colors.glassStrong,
              borderRadius: BorderRadius.circular(KesongRadius.xxl),
              border: Border.all(color: colors.line),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: colors.shadowCard,
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Row(
              children: <Widget>[
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: _NavButton(
                      item: items[i],
                      selected: i == currentIndex,
                      onTap: () {
                        if (i == currentIndex) return;
                        KesongHaptics.selection();
                        onSelect(i);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final KesongNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = selected
        ? (colors.isJelly ? colors.onAccent : colors.accentInk)
        : colors.muted;
    final bgStart = Color.lerp(colors.surface, colors.accent, 0.14)!;
    final bgEnd = Color.lerp(colors.surface, colors.accent, 0.24)!;
    final selectedGradient = colors.isJelly
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[colors.accent, colors.accent2],
          )
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[bgStart, bgEnd],
          );

    return Semantics(
      button: true,
      selected: selected,
      label: item.showBadge ? '${item.label}，有新版本' : item.label,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.95,
        child: SizedBox.expand(
          child: AnimatedContainer(
            duration: KesongMotion.normal,
            curve: KesongMotion.emphasized,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              gradient: selected ? selectedGradient : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: <Widget>[
                      AnimatedScale(
                        scale: selected ? 1.0 : 0.94,
                        duration: KesongMotion.normal,
                        curve: KesongMotion.gentle,
                        child: AnimatedSwitcher(
                          duration: KesongMotion.normal,
                          switchInCurve: KesongMotion.emphasized,
                          switchOutCurve: KesongMotion.exit,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: ScaleTransition(
                                  scale: animation,
                                  child: child,
                                ),
                              ),
                          child: Icon(
                            selected ? item.activeIcon : item.icon,
                            key: ValueKey<bool>(selected),
                            size: 20,
                            color: fg,
                          ),
                        ),
                      ),
                      if (item.showBadge)
                        Positioned(
                          top: -2,
                          right: -3,
                          child: Container(
                            key: const Key('nav-update-dot'),
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: colors.danger,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.glassStrong,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                AnimatedDefaultTextStyle(
                  duration: KesongMotion.normal,
                  curve: KesongMotion.standard,
                  style: theme.textTheme.labelMedium!.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  child: Text(item.label),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 手机横屏左侧通高毛玻璃 Rail（画板 05B-01）：
/// 顶部可颂 Logo、中部「发现 / 我的」图标+文字胶囊、底部酥酥陪伴角色。
class KesongLandscapeRail extends StatelessWidget {
  const KesongLandscapeRail({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onSelect,
  });

  final List<KesongNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return ClipRRect(
      key: const Key('shell-landscape-rail'),
      borderRadius: BorderRadius.circular(KesongRadius.xxl + 2),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          width: kKesongLandscapeRailWidth,
          padding: const EdgeInsets.fromLTRB(5, 12, 5, 10),
          decoration: BoxDecoration(
            color: colors.glassStrong,
            borderRadius: BorderRadius.circular(KesongRadius.xxl + 2),
            border: Border.all(color: colors.glassLine),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: colors.shadowCard,
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.only(top: 2, bottom: KesongSpace.lg),
                child: KesongLogoMark(size: 38),
              ),
              for (var i = 0; i < items.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: KesongSpace.xs),
                _LandscapeRailItem(
                  item: items[i],
                  selected: i == currentIndex,
                  onTap: () {
                    if (i == currentIndex) return;
                    KesongHaptics.selection();
                    onSelect(i);
                  },
                ),
              ],
              const Spacer(),
              IgnorePointer(
                child: KesongMascot(pose: KesongMascotPose.heart, size: 46),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LandscapeRailItem extends StatelessWidget {
  const _LandscapeRailItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final KesongNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    // 奶油浅色实心浅珊瑚对比度不够 AA：沿用底部导航浅底深字规则；琉璃用主色实心。
    final fg = selected
        ? (colors.isJelly ? colors.onAccent : colors.accentInk)
        : colors.inkSoft;
    final bg = selected
        ? (colors.isJelly
              ? colors.accent
              : Color.lerp(colors.accent, colors.surface, 0.72)!)
        : Colors.transparent;
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: 10.5,
      height: 1.1,
      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
      color: fg,
    );
    return KesongPressable(
      onTap: onTap,
      scale: 0.95,
      semanticLabel: item.label,
      child: AnimatedContainer(
        duration: KesongMotion.normal,
        curve: KesongMotion.emphasized,
        width: 62,
        height: 56,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(KesongRadius.lg),
          boxShadow: selected
              ? <BoxShadow>[
                  BoxShadow(
                    color: colors.accent.withValues(
                      alpha: colors.isJelly ? 0.3 : 0.18,
                    ),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  selected ? item.activeIcon : item.icon,
                  size: 20,
                  color: fg,
                ),
                const SizedBox(height: 4),
                Text(item.label, style: labelStyle),
              ],
            ),
            if (item.showBadge)
              Positioned(
                top: 9,
                right: 12,
                child: Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: colors.danger,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
