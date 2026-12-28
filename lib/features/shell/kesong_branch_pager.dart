import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/haptics.dart';

/// 底部双 Tab 分支容器：在「发现」与「我的」之间支持整页跟手左右滑动，
/// 两页常驻（Offstage + TickerMode 保活，切走再回来搜索词、滚动位置都在）。
///
/// 手势边界：
/// - 屏幕最左/最右 20dp 不响应切页，把系统边缘返回手势留给系统；
/// - 页内横向列表（音源筛选、猜你喜欢、账号切换器）会优先赢得手势，不触发切页；
/// - 「减弱动效」开启时不跟手，松手后直接切换；
/// - 「左右滑动切换页面」关闭时只保留底部导航点按切换。
class KesongBranchPager extends ConsumerStatefulWidget {
  const KesongBranchPager({
    super.key,
    required this.currentIndex,
    required this.children,
    required this.onBranchSelected,
  });

  final int currentIndex;
  final List<Widget> children;
  final ValueChanged<int> onBranchSelected;

  @override
  ConsumerState<KesongBranchPager> createState() => _KesongBranchPagerState();
}

class _KesongBranchPagerState extends ConsumerState<KesongBranchPager>
    with SingleTickerProviderStateMixin {
  /// 屏幕边缘留给系统返回手势的宽度。
  static const double _edgeGuard = 20;

  /// 拖过屏幕宽度的这个比例就切换。
  static const double _switchThreshold = 0.26;

  /// 松手时甩动速度达到这个值直接切换（逻辑像素/秒）。
  static const double _flingVelocity = 700;

  /// 已经到头还硬拖时的橡皮筋最大位移（页面比例）。
  static const double _overdrag = 0.16;

  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: KesongMotion.page,
  )..addListener(_handleSettleTick);

  /// 当前落定的分支（或正在前往的目标分支）。
  late int _targetIndex;

  /// 视觉进度：0 = 发现，1 = 我的；越界时是橡皮筋回弹区间。
  late double _progress;

  /// 已经挂载过的分支：首次滑到/切到某页时才挂载它的 Navigator，
  /// 避免冷启动就把「我的」页的数据请求提前触发；挂载后常驻保活。
  final Set<int> _mountedBranches = <int>{};

  double _from = 0;
  double _to = 0;
  bool _dragging = false;
  double _dragOrigin = 0;
  double _dragStartX = 0;
  double _dragDx = 0;
  double _pageWidth = 0;

  @override
  void initState() {
    super.initState();
    _targetIndex = widget.currentIndex;
    _progress = widget.currentIndex.toDouble();
    _from = _progress;
    _to = _progress;
    _mountedBranches.add(widget.currentIndex);
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant KesongBranchPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentIndex == _targetIndex) return;
    // 底部导航点按等外部切换：走同一套横移过渡。
    _targetIndex = widget.currentIndex;
    _dragging = false;
    FocusManager.instance.primaryFocus?.unfocus();
    if (ref.read(appSettingsProvider).reduceMotion) {
      _settle.stop();
      setState(() {
        _from = _to = _progress = _targetIndex.toDouble();
      });
    } else {
      _animateTo(_targetIndex.toDouble());
    }
  }

  bool get _transitioning => _dragging || _settle.isAnimating;

  double get _transitionMix {
    final clamped = _progress.clamp(0.0, 1.0);
    return math.sin(math.pi * clamped).abs();
  }

  void _handleSettleTick() {
    if (!mounted) return;
    final t = KesongMotion.emphasized.transform(_settle.value);
    setState(() {
      _progress = _from + (_to - _from) * t;
    });
  }

  void _animateTo(double target) {
    final distance = (target - _progress).abs().clamp(0.0, 1.0);
    final ms = (KesongMotion.page.inMilliseconds * (0.45 + 0.55 * distance))
        .round();
    _from = _progress;
    _to = target;
    _settle.duration = Duration(milliseconds: ms);
    _settle.forward(from: 0);
  }

  void _onDragStart(DragStartDetails details) {
    if (widget.children.length < 2) return;
    if (!ref.read(appSettingsProvider).swipeSwitchEnabled) return;
    if (_settle.isAnimating) return;
    final width = _pageWidth;
    if (width <= 0) return;
    final x = details.localPosition.dx;
    if (x < _edgeGuard || x > width - _edgeGuard) return;
    _dragging = true;
    _dragOrigin = _progress;
    _dragStartX = x;
    _dragDx = 0;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    if (!ref.read(appSettingsProvider).swipeSwitchEnabled) return;
    final width = _pageWidth;
    if (width <= 0) return;
    _dragDx = details.localPosition.dx - _dragStartX;
    // 减弱动效：页面不跟手，只记住拖了多远，松手时按距离和甩速决策。
    if (ref.read(appSettingsProvider).reduceMotion) return;
    final delta = _dragDx / width;
    var next = _dragOrigin - delta;
    final minProgress = 0.0;
    final maxProgress = (widget.children.length - 1).toDouble();
    if (next < minProgress) {
      next = minProgress - _rubber((minProgress - next).clamp(0.0, 1.0));
    } else if (next > maxProgress) {
      next = maxProgress + _rubber((next - maxProgress).clamp(0.0, 1.0));
    }
    if (next == _progress) return;
    setState(() => _progress = next);
  }

  /// 越拖越沉的橡皮筋阻尼（输入是越界页数，输出是实际位移页数）。
  double _rubber(double overshoot) {
    return _overdrag * (overshoot / (overshoot + 0.6));
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    final current = _targetIndex;
    var target = current;
    final velocity = details.velocity.pixelsPerSecond.dx;
    final width = _pageWidth;
    // 减弱动效时 _progress 不跟手，用实际拖动距离折算进度来判定。
    final progress = ref.read(appSettingsProvider).reduceMotion && width > 0
        ? current - (_dragDx / width).clamp(-1.0, 1.0)
        : _progress;
    final goNext =
        velocity <= -_flingVelocity || progress >= current + _switchThreshold;
    final goPrev =
        velocity >= _flingVelocity || progress <= current - _switchThreshold;
    if (goNext && current < widget.children.length - 1) {
      target = current + 1;
    } else if (goPrev && current > 0) {
      target = current - 1;
    }
    _settleTo(target);
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _settleTo(_targetIndex);
  }

  void _settleTo(int target) {
    final settings = ref.read(appSettingsProvider);
    final changed = target != widget.currentIndex;
    _targetIndex = target;
    if (changed) {
      FocusManager.instance.primaryFocus?.unfocus();
      if (settings.hapticsEnabled) KesongHaptics.selection();
      // 立刻同步路由分支（底栏高亮跟着更新），视觉再用过渡收尾。
      widget.onBranchSelected(target);
    }
    if (settings.reduceMotion) {
      _settle.stop();
      setState(() {
        _from = _to = _progress = target.toDouble();
      });
      return;
    }
    setState(() {});
    _animateTo(target.toDouble());
  }

  Widget _buildBranch(int index, double width, double mix) {
    final distance = (_progress - index).abs();
    final visible = distance < 0.999;
    final dx = (index - _progress) * width;
    final radius = mix > 0.001
        ? BorderRadius.circular(KesongRadius.lg * mix)
        : BorderRadius.zero;
    return Offstage(
      key: ValueKey<String>('branch-slot-$index'),
      offstage: !visible,
      child: TickerMode(
        enabled: visible,
        child: IgnorePointer(
          ignoring: !visible || _transitioning,
          child: ExcludeSemantics(
            excluding: !visible,
            child: Transform.translate(
              offset: Offset(dx, 0),
              child: ClipRRect(
                borderRadius: radius,
                child: RepaintBoundary(child: widget.children[index]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _pageWidth = constraints.maxWidth;
        final mix = _transitionMix;
        // 开始滑入或落定到某分支时才首次挂载它，之后一直留在树里保活。
        for (var i = 0; i < widget.children.length; i++) {
          if ((_progress - i).abs() < 0.999) _mountedBranches.add(i);
        }
        return GestureDetector(
          key: const ValueKey<String>('kesong-branch-pager'),
          behavior: HitTestBehavior.translucent,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: _onDragStart,
          onHorizontalDragUpdate: _onDragUpdate,
          onHorizontalDragEnd: _onDragEnd,
          onHorizontalDragCancel: _onDragCancel,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.hardEdge,
            children: <Widget>[
              for (var i = 0; i < widget.children.length; i++)
                if (_mountedBranches.contains(i))
                  _buildBranch(i, constraints.maxWidth, mix),
            ],
          ),
        );
      },
    );
  }
}
