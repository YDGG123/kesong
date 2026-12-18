import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// 骨架屏色块：柔和扫光，单控制器驱动。
class MoeSkeleton extends StatefulWidget {
  const MoeSkeleton({
    super.key,
    this.width,
    this.height = 16,
    this.radius = MoeRadius.sm,
    this.shape = BoxShape.rectangle,
  });

  final double? width;
  final double height;
  final double radius;
  final BoxShape shape;

  @override
  State<MoeSkeleton> createState() => _MoeSkeletonState();
}

class _MoeSkeletonState extends State<MoeSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final base = colors.surfaceSoft;
    final highlight = colors.isJelly
        ? Color.alphaBlend(colors.surfaceAt(0.75), base)
        : Color.lerp(colors.surfaceSoft, colors.surface, 0.75)!;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            shape: widget.shape,
            borderRadius: widget.shape == BoxShape.circle
                ? null
                : BorderRadius.circular(widget.radius),
            gradient: LinearGradient(
              begin: Alignment(-1.6 + 3.2 * t, -0.2),
              end: Alignment(-0.6 + 3.2 * t, 0.2),
              colors: <Color>[base, highlight, base],
              stops: const <double>[0.0, 0.5, 1.0],
            ),
          ),
        );
      },
    );
  }
}
