import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// 基础卡片。
///
/// - 奶油烘焙：白底/深色面、细描边、柔和阴影。
/// - 琉璃果冻：半透明玻璃卡片，顶部斜向反光 + 亮边 + 柔光落影。
class KesongCard extends StatelessWidget {
  const KesongCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(KesongSpace.md),
    this.margin,
    this.color,
    this.gradient,
    this.radius = KesongRadius.lg,
    this.border = true,
    this.shadow = true,
    this.width,
    this.height,
    this.clipBehavior = Clip.none,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final Gradient? gradient;
  final double radius;
  final bool border;
  final bool shadow;
  final double? width;
  final double? height;
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final jelly = colors.isJelly;
    final baseColor = color ?? colors.surface;
    final effectiveGradient =
        gradient ??
        (jelly
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                stops: const <double>[0.0, 0.46, 1.0],
                colors: <Color>[colors.glassShine, baseColor, baseColor],
              )
            : null);
    return Container(
      width: width,
      height: height,
      margin: margin,
      clipBehavior: clipBehavior,
      decoration: BoxDecoration(
        color: effectiveGradient == null ? baseColor : null,
        gradient: effectiveGradient,
        borderRadius: BorderRadius.circular(radius),
        border: border
            ? Border.all(
                color: jelly
                    ? Color.alphaBlend(colors.lineSoft, colors.glassLine)
                    : colors.lineSoft,
              )
            : null,
        boxShadow: shadow
            ? <BoxShadow>[
                BoxShadow(
                  color: colors.shadowSoft,
                  blurRadius: jelly ? 28 : 22,
                  offset: Offset(0, jelly ? 10 : 8),
                ),
              ]
            : null,
      ),
      padding: padding,
      child: child,
    );
  }
}
