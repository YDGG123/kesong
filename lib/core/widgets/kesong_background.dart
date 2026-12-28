import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// 全应用统一背景。
///
/// - 奶油烘焙：奶油底 + 顶部暖光晕。
/// - 琉璃果冻：青提汽水底 + 三颗柔光色团（蜜桃 / 薄荷 / 天蓝），低饱和、通透。
class KesongBackground extends StatelessWidget {
  const KesongBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    if (!colors.isJelly) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: colors.bg,
          gradient: RadialGradient(
            center: const Alignment(0, -1.25),
            radius: 1.35,
            colors: <Color>[colors.bgGlow, colors.bgGlow.withValues(alpha: 0)],
            stops: const <double>[0.0, 0.72],
          ),
        ),
        child: child,
      );
    }

    return Stack(
      clipBehavior: Clip.hardEdge,
      children: <Widget>[
        Positioned.fill(child: ColoredBox(color: colors.bg)),
        Positioned(
          top: -190,
          left: -130,
          child: _MeshBlob(color: colors.meshA, size: 380),
        ),
        Positioned(
          top: -70,
          right: -160,
          child: _MeshBlob(color: colors.meshB, size: 440),
        ),
        Positioned(
          bottom: -210,
          left: -40,
          child: _MeshBlob(color: colors.meshC, size: 420),
        ),
        child,
      ],
    );
  }
}

class _MeshBlob extends StatelessWidget {
  const _MeshBlob({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: <Color>[color, color.withValues(alpha: 0)],
            stops: const <double>[0.0, 0.74],
          ),
        ),
      ),
    );
  }
}
