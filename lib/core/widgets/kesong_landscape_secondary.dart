import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'kesong_background.dart';
import 'kesong_pressable.dart';
import 'kesong_responsive.dart';

/// 二级页横屏骨架（画板 926 × 428）：顶栏返回胶囊 + 标题/副标题 + 右侧动作，
/// 下方「左信息/导航列 + 右主内容列」。
///
/// 只用于 [kesongIsCompactLandscape] 分支；竖屏继续走各页原来的布局。
const double kKesongLandscapeTopBarHeight = 44;
const double kKesongLandscapeBackSize = 38;
const double kKesongLandscapeSideGap = 12;

/// 二级页横屏左安全边距（避开横向刘海，无刘海时为画板的 44pt）。
double kesongSecondaryLandscapeLeft(BuildContext context) {
  final leftSafe = MediaQuery.viewPaddingOf(context).left;
  return leftSafe >= 20 ? math.max(44.0, leftSafe) : 44.0;
}

/// 二级页横屏右安全边距（默认 22pt）。
double kesongSecondaryLandscapeRight(BuildContext context) =>
    math.max(22.0, MediaQuery.viewPaddingOf(context).right);

enum KesongLandscapeActionTone { normal, primary, soft, danger }

/// 二级页横屏顶栏动作胶囊：视觉高 34pt，热区 44pt。
class KesongLandscapeActionPill extends StatelessWidget {
  const KesongLandscapeActionPill({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.tone = KesongLandscapeActionTone.normal,
    this.tooltip,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final KesongLandscapeActionTone tone;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final (Color bg, Color fg, Color? border) = switch (tone) {
      KesongLandscapeActionTone.primary => (
        colors.accent,
        colors.onAccent,
        null,
      ),
      KesongLandscapeActionTone.soft => (
        colors.accentSoft,
        colors.accentInk,
        null,
      ),
      KesongLandscapeActionTone.danger => (
        colors.danger.withValues(alpha: 0.12),
        colors.danger,
        null,
      ),
      KesongLandscapeActionTone.normal => (
        colors.surface,
        colors.inkSoft,
        colors.lineSoft,
      ),
    };
    final enabled = onTap != null;
    final pill = KesongPressable(
      onTap: onTap,
      scale: 0.96,
      semanticLabel: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: KesongTouch.minTarget,
          minWidth: KesongTouch.minTarget,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Opacity(
            opacity: enabled ? 1 : 0.45,
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: KesongSpace.sm),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
                border: border == null ? null : Border.all(color: border),
                boxShadow: tone == KesongLandscapeActionTone.primary
                    ? <BoxShadow>[
                        BoxShadow(
                          color:
                              (colors.isJelly
                                      ? colors.accent
                                      : colors.accentInk)
                                  .withValues(alpha: 0.28),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (icon != null) ...<Widget>[
                    Icon(icon, size: 15, color: fg),
                    const SizedBox(width: 5),
                  ],
                  Text(
                    label,
                    maxLines: 1,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: fg,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? pill : Tooltip(message: tooltip!, child: pill);
  }
}

/// 二级页横屏顶栏圆形图标动作（如刷新）。
class KesongLandscapeIconAction extends StatelessWidget {
  const KesongLandscapeIconAction({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final enabled = onTap != null;
    final button = KesongPressable(
      onTap: onTap,
      scale: 0.94,
      semanticLabel: tooltip,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: KesongTouch.minTarget,
          minHeight: KesongTouch.minTarget,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Opacity(
            opacity: enabled ? 1 : 0.45,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: colors.surface,
                shape: BoxShape.circle,
                border: Border.all(color: colors.lineSoft),
              ),
              child: Icon(icon, size: 17, color: colors.inkSoft),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

/// 二级页横屏骨架。
class KesongLandscapeSecondaryScaffold extends StatelessWidget {
  const KesongLandscapeSecondaryScaffold({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const <Widget>[],
    this.left,
    this.leftWidth = 236,
    this.onBack,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? left;
  final double leftWidth;
  final VoidCallback? onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: kesongSecondaryLandscapeLeft(context),
        right: kesongSecondaryLandscapeRight(context),
        top: 6,
        bottom: 10,
      ),
      child: Column(
        children: <Widget>[
          SizedBox(
            height: kKesongLandscapeTopBarHeight,
            child: Row(
              children: <Widget>[
                _KesongLandscapeBackButton(onBack: onBack),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                for (final action in actions) ...<Widget>[
                  const SizedBox(width: 8),
                  action,
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (left != null) ...<Widget>[
                  SizedBox(width: leftWidth, child: left),
                  const SizedBox(width: kKesongLandscapeSideGap),
                ],
                Expanded(child: child),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KesongLandscapeBackButton extends StatelessWidget {
  const _KesongLandscapeBackButton({this.onBack});

  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    void handleBack() {
      if (onBack != null) {
        onBack!();
        return;
      }
      final navigator = Navigator.of(context);
      if (navigator.canPop()) {
        navigator.pop();
      }
    }

    return Tooltip(
      message: '返回',
      child: Semantics(
        button: true,
        label: '返回',
        child: KesongPressable(
          onTap: handleBack,
          scale: 0.94,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: KesongTouch.minTarget,
              minHeight: KesongTouch.minTarget,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Container(
                width: kKesongLandscapeBackSize,
                height: kKesongLandscapeBackSize,
                decoration: BoxDecoration(
                  color: colors.surfaceSolid,
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.glassLine),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: colors.shadowSoft,
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(
                  Icons.arrow_back_ios_new_rounded,
                  size: 17,
                  color: colors.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 横屏二级页内容容器：顶部不滚动、其余可滚，背景透明。
class KesongLandscapeScroll extends StatelessWidget {
  const KesongLandscapeScroll({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
    this.controller,
    this.physics,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final ScrollController? controller;
  final ScrollPhysics? physics;

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: controller,
      physics: physics,
      padding: padding,
      children: children,
    );
  }
}

/// 二级页横屏整页外壳：背景 + 状态栏安全区 + 骨架。
class KesongLandscapeSecondaryPage extends StatelessWidget {
  const KesongLandscapeSecondaryPage({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const <Widget>[],
    this.left,
    this.leftWidth = 236,
    this.onBack,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? left;
  final double leftWidth;
  final VoidCallback? onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: KesongLandscapeSecondaryScaffold(
            title: title,
            subtitle: subtitle,
            actions: actions,
            left: left,
            leftWidth: leftWidth,
            onBack: onBack,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 横屏二级页右列空/错/加载等状态的居中包装：允许在小高度下滚动不溢出。
class KesongLandscapeStatePane extends StatelessWidget {
  const KesongLandscapeStatePane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(child: child),
        ),
      ),
    );
  }
}
