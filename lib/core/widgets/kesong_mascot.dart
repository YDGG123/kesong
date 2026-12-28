import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import 'kesong_pressable.dart';

/// 吉祥物「酥酥」的姿态。
///
/// 设计约定：只出现在空态 / 引导 / 加载语境与封面卡探头里，不叠加在正文上；
/// 同一页最多一处大插画。
enum KesongMascotPose {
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

  const KesongMascotPose(this.label);

  final String label;
}

/// 两套皮肤各有一组酥酥素材：奶油烘焙为烘焙暖色，琉璃果冻为青提透明质感。
class KesongMascot extends ConsumerStatefulWidget {
  const KesongMascot({
    super.key,
    required this.pose,
    this.size = 96,
    this.breathe = true,
  });

  final KesongMascotPose pose;
  final double size;

  /// 常驻小动作（上下轻弹、轻微左右摆、缩放呼吸）；
  /// 设置里开启「减弱动效」或跑在测试环境里时自动停住。
  final bool breathe;

  @override
  ConsumerState<KesongMascot> createState() => _KesongMascotState();
}

class _KesongMascotState extends ConsumerState<KesongMascot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: KesongMascotMotion.durationFor(widget.pose),
  );

  @override
  void didUpdateWidget(covariant KesongMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pose != widget.pose) {
      final duration = KesongMascotMotion.durationFor(widget.pose);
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
    final colors = KesongColors.of(context);
    final reduceMotion = ref.watch(
      appSettingsProvider.select((settings) => settings.reduceMotion),
    );
    // 只让动画在测试环境停住（WidgetTester.pumpAndSettle 需要画面静止），
    // 真机 debug 与 release 都会持续动；设置里的「减弱动效」同样会停住。
    final animate =
        widget.breathe && !reduceMotion && !KesongMascotMotion.isTestBinding;
    _sync(animate);
    final styleDir = colors.isJelly ? 'jelly' : 'cream';
    // 轻动效最多放大到约 1.075 倍，按 1.15 倍解码留一点余量，避免动效时发虚。
    final decodeSide = math.max(1, (widget.size * 1.15).ceil());
    final image = Image.asset(
      'assets/mascot/$styleDir/${widget.pose.name}.webp',
      width: widget.size,
      height: widget.size,
      cacheWidth: decodeSide,
      cacheHeight: decodeSide,
      useLogicalCacheSize: true,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      semanticLabel: '酥酥 · ${widget.pose.label}',
    );
    if (!widget.breathe) {
      return SizedBox(width: widget.size, height: widget.size, child: image);
    }
    final motion = KesongMascotMotion.forPose(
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

class KesongMascotMotion {
  const KesongMascotMotion({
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

  /// Widget 测试环境（AutomatedTestWidgetsFlutterBinding）里停住动画，
  /// 否则 pumpAndSettle 会被无限动画卡住；真机/模拟器都照常播放。
  static bool get isTestBinding =>
      WidgetsBinding.instance.runtimeType.toString().contains('Test');

  static Duration durationFor(KesongMascotPose pose) {
    switch (pose) {
      case KesongMascotPose.sleep:
        return const Duration(milliseconds: 3400);
      case KesongMascotPose.heart:
        return const Duration(milliseconds: 1000);
      case KesongMascotPose.sad:
        return const Duration(milliseconds: 2200);
      case KesongMascotPose.hero:
      case KesongMascotPose.search:
      case KesongMascotPose.sun:
      case KesongMascotPose.radio:
        return const Duration(milliseconds: 1700);
    }
  }

  static KesongMascotMotion forPose(KesongMascotPose pose, {double scale = 1}) {
    final s = scale.clamp(0.55, 1.15);
    switch (pose) {
      case KesongMascotPose.sleep:
        return KesongMascotMotion(
          lift: 1.4 * s,
          swayX: 0.4 * s,
          tilt: 0.018,
          growX: 0.024,
          growY: 0.036,
        );
      case KesongMascotPose.heart:
        return KesongMascotMotion(
          lift: 2.6 * s,
          swayX: 0.7 * s,
          tilt: 0.03,
          growX: 0.075,
          growY: 0.075,
        );
      case KesongMascotPose.sad:
        return KesongMascotMotion(
          lift: 1.8 * s,
          swayX: 0.6 * s,
          tilt: 0.016,
          growX: 0.02,
          growY: 0.03,
        );
      case KesongMascotPose.search:
        return KesongMascotMotion(
          lift: 3.0 * s,
          swayX: 1.0 * s,
          tilt: 0.032,
          growX: 0.032,
          growY: 0.045,
        );
      case KesongMascotPose.hero:
      case KesongMascotPose.sun:
      case KesongMascotPose.radio:
        return KesongMascotMotion(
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
class KesongMascotTip extends StatelessWidget {
  const KesongMascotTip({
    super.key,
    required this.pose,
    required this.text,
    this.onTap,
    this.mascotSize = 54,
  });

  final KesongMascotPose pose;
  final String text;
  final VoidCallback? onTap;
  final double mascotSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surfaceAt(colors.isJelly ? 0.78 : 0.92),
        borderRadius: BorderRadius.circular(KesongRadius.pill),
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
        KesongMascot(pose: pose, size: mascotSize),
        const SizedBox(width: 8),
        Flexible(child: bubble),
      ],
    );
    if (onTap == null) return row;
    return KesongPressable(
      onTap: onTap,
      scale: 0.98,
      semanticLabel: text,
      child: row,
    );
  }
}
