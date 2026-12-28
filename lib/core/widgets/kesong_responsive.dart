import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// 手机紧凑横屏：宽度大于高度且高度小于 600pt。
/// iPad 等大屏横屏高度充足，不套紧凑横屏骨架，保持宽松布局。
bool kesongIsCompactLandscape(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width > size.height && size.height < 600;
}

/// 横屏左 Rail 外左缘：避开横屏刘海/灵动岛（有横向安全区时至少 44pt，无则 20pt）。
double kesongLandscapeRailLeft(BuildContext context) {
  final leftSafe = MediaQuery.viewPaddingOf(context).left;
  return leftSafe >= 20 ? math.max(44.0, leftSafe) : 20.0;
}

/// 横屏左 Rail 宽度（画板 74pt）。
const double kKesongLandscapeRailWidth = 74;

/// 横屏主内容左缘（画板 926 宽下为 136pt）。
double kesongLandscapeContentLeft(BuildContext context) =>
    kesongLandscapeRailLeft(context) +
    kKesongLandscapeRailWidth +
    KesongSpace.lg;

/// 横屏主内容右安全边距（避开右侧灵动岛时自动外推，否则 22pt）。
double kesongLandscapeContentRight(BuildContext context) =>
    math.max(22.0, MediaQuery.viewPaddingOf(context).right);

/// 底部停靠 Dock 迷你播放条高度与底边距。
const double kKesongLandscapeDockHeight = 56;
double kesongLandscapeDockBottom(BuildContext context) {
  final bottomSafe = MediaQuery.viewPaddingOf(context).bottom;
  // iPhone 横屏 home indicator 区域约 21pt，Dock 贴于手势横条上方微留呼吸。
  return bottomSafe > 0 ? bottomSafe * 0.56 : 12.0;
}

/// 壳层给主内容区让位的左右 padding（页面自身还有 KesongGutter.page 内边距，
/// 此处扣除它使页面内容恰好落在画板 x=136 ~ 右22pt 的位置，不重复叠加 gutter）。
double kesongLandscapeBodyPaddingLeft(BuildContext context) =>
    math.max(0.0, kesongLandscapeContentLeft(context) - KesongGutter.page);
double kesongLandscapeBodyPaddingRight(BuildContext context) =>
    math.max(0.0, kesongLandscapeContentRight(context) - KesongGutter.page);

/// 横屏主内容区底部滚动 inset：给底部停靠 Dock 留足空间，杜绝浮条压正文标题。
double kesongLandscapeBottomInset(BuildContext context) =>
    kKesongLandscapeDockHeight +
    kesongLandscapeDockBottom(context) +
    KesongSpace.md;

/// 壳层底部预留：竖屏沿用原悬浮播放条/导航高度；横屏用固定停靠 Dock 高度精确预留。
double kesongShellBottomClearance(
  BuildContext context, {
  required bool hasPlayer,
}) {
  if (!kesongIsCompactLandscape(context)) {
    final base = MediaQuery.paddingOf(context).bottom + 76;
    return hasPlayer ? base + 72 : base;
  }
  // 即便暂未开始播放也预留 Dock 空间，避免开播后正文末行被浮条盖住。
  return kesongLandscapeBottomInset(context);
}

/// 居中宽幅浮层（歌词海报等）的限高。
double kesongLandscapeMaxSheetHeight(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return math.max(240.0, size.height - 24);
}

/// 横屏右侧抽屉宽度（画板 394pt；小屏保证左侧留出至少 140pt 遮罩可点关闭）。
double kesongLandscapeDrawerWidth(double screenWidth) =>
    math.min(394.0, math.max(240.0, screenWidth - 140));
