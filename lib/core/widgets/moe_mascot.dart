import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import 'moe_pressable.dart';

/// 吉祥物「酥酥」的姿态。
enum MoeMascotPose {
  /// 主形象：举着黑胶、戴奶油白耳机。
  hero('主形象'),

  /// 打盹：空态 / 离线缓存 / 暂无内容。
  sleep('打盹'),

  /// 举放大镜：搜索聚焦 / 无结果。
  search('搜索中'),

  /// 晒太阳：每日推荐 / 登录引导。
  sun('晒太阳'),

  /// 电台主播：私人 FM。
  radio('电台主播'),

  /// 抱心心：喜欢 / 收藏成功 / 提示语。
  heart('抱心心'),

  /// 委屈：错误 / 断网。
  sad('委屈');

  const MoeMascotPose(this.label);

  final String label;
}

/// 两套皮肤各有一组酥酥素材：奶油烘焙为烘焙暖色，琉璃果冻为青提透明质感。
class MoeMascot extends ConsumerStatefulWidget {
  const MoeMascot({
    super.key,
    required this.pose,
    this.size = 96,
    this.breathe = true,
  });

  final MoeMascotPose pose;
  final double size;

  /// 常驻小动作（上下轻弹、轻微左右摆、缩放呼吸）。
  final bool breathe;

  @override
  ConsumerState<MoeMascot> createState() => _MoeMascotState();
}

class _MoeMascotState extends ConsumerState<MoeMascot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: MoeMascotMotion.durationFor(widget.pose),
  );

  @override
  void didUpdateWidget(covariant MoeMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pose != widget.pose) {
      final duration = MoeMascotMotion.durationFor(widget.pose);
      if (_controller.duration != duration) {
        _controller.duration = duration;
        if (_controller.isAnimating) _controller.repeat(reverse: true);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _sync(bool animate) {
    if (animate) {
      if (!_controller.isAnimating) {
        _controller.repeat(reverse: true);
      }
    } else if (_controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final reduceMotion = ref.watch(
      appSettingsProvider.select((settings) => settings.reduceMotion),
    );
    // 只让动画在测试环境停住（WidgetTester.pumpAndSettle 需要画面静止）。
    final animate =
        widget.breathe && !reduceMotion && !MoeMascotMotion.isTestBinding;
    _sync(animate);
    final styleDir = colors.isJelly ? 'jelly' : 'cream';
    final image = Image.asset(
      'assets/mascot/$styleDir/${widget.pose.name}.png',
      width: widget.size,
      height: widget.size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      semanticLabel: '酥酥 · ${widget.pose.label}',
    );
    if (!widget.breathe) {
      return SizedBox(width: widget.size, height: widget.size, child: image);
    }
    final motion = MoeMascotMotion.forPose(
      widget.pose,
      scale: widget.size / 96,
    );
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final phase = _controller.value;
        final t = Curves.easeInOutSine.transform(phase);
        final wobble = math.sin(phase * math.pi * 2);
        return Transform.translate(
          offset: Offset(wobble * motion.swayX * t, -motion.lift * t),
          child: Transform.rotate(
            angle: wobble * motion.tilt,
            child: Transform.scale(
              scaleX: 1 + motion.growX * t,
              scaleY: 1 + motion.growY * t,
              child: child,
            ),
          ),
        );
      },
      child: SizedBox(width: widget.size, height: widget.size, child: image),
    );
  }
}

class MoeMascotMotion {
  const MoeMascotMotion({
    required this.lift,
    required this.swayX,
    required this.tilt,
    required this.growX,
    required this.growY,
  });

  final double lift;
  final double swayX;
  final double tilt;
  final double growX;
  final double growY;

  /// Widget 测试环境（AutomatedTestWidgetsFlutterBinding）里停住动画。
  static bool get isTestBinding =>
      WidgetsBinding.instance.runtimeType.toString().contains('Test');

  static Duration durationFor(MoeMascotPose pose) {
    switch (pose) {
      case MoeMascotPose.sleep:
        return const Duration(milliseconds: 3400);
      case MoeMascotPose.heart:
        return const Duration(milliseconds: 1000);
      case MoeMascotPose.sad:
        return const Duration(milliseconds: 2200);
      case MoeMascotPose.hero:
      case MoeMascotPose.search:
      case MoeMascotPose.sun:
      case MoeMascotPose.radio:
        return const Duration(milliseconds: 1700);
    }
  }

  static MoeMascotMotion forPose(MoeMascotPose pose, {double scale = 1}) {
    final s = scale.clamp(0.55, 1.15);
    switch (pose) {
      case MoeMascotPose.sleep:
        return MoeMascotMotion(
          lift: 1.4 * s,
          swayX: 0.4 * s,
          tilt: 0.018,
          growX: 0.024,
          growY: 0.036,
        );
      case MoeMascotPose.heart:
        return MoeMascotMotion(
          lift: 2.6 * s,
          swayX: 0.7 * s,
          tilt: 0.03,
          growX: 0.075,
          growY: 0.075,
        );
      case MoeMascotPose.sad:
        return MoeMascotMotion(
          lift: 1.8 * s,
          swayX: 0.6 * s,
          tilt: 0.016,
          growX: 0.02,
          growY: 0.03,
        );
      case MoeMascotPose.search:
        return MoeMascotMotion(
          lift: 3.0 * s,
          swayX: 1.0 * s,
          tilt: 0.032,
          growX: 0.032,
          growY: 0.045,
        );
      case MoeMascotPose.hero:
      case MoeMascotPose.sun:
      case MoeMascotPose.radio:
        return MoeMascotMotion(
          lift: 4.4 * s,
          swayX: 1.4 * s,
          tilt: 0.05,
          growX: 0.038,
          growY: 0.056,
        );
    }
  }
}

/// 酥酥气泡提示：小酥酥 + 一句人话，可点按触发动作。
class MoeMascotTip extends StatelessWidget {
  const MoeMascotTip({
    super.key,
    required this.pose,
    required this.text,
    this.onTap,
    this.mascotSize = 54,
  });

  final MoeMascotPose pose;
  final String text;
  final VoidCallback? onTap;
  final double mascotSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surfaceAt(colors.isJelly ? 0.78 : 0.92),
        borderRadius: BorderRadius.circular(MoeRadius.pill),
        border: Border.all(
          color: colors.isJelly ? colors.glassLine : colors.lineSoft,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: colors.inkSoft,
          height: 1.35,
        ),
      ),
    );
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        MoeMascot(pose: pose, size: mascotSize),
        const SizedBox(width: 8),
        Flexible(child: bubble),
      ],
    );
    if (onTap == null) return row;
    return MoePressable(
      onTap: onTap,
      scale: 0.98,
      semanticLabel: text,
      child: row,
    );
  }
}
