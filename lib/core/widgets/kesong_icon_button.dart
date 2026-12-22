import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'kesong_pressable.dart';

/// 44pt 圆形图标按钮，用于顶部栏/返回等。
class KesongIconButton extends StatelessWidget {
  const KesongIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.filled = true,
    this.size = KesongTouch.minTarget,
    this.iconSize = 20,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool filled;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final button = KesongPressable(
      onTap: onTap,
      semanticLabel: tooltip,
      child: AnimatedContainer(
        duration: KesongMotion.normal,
        curve: KesongMotion.standard,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: filled ? colors.surface : Colors.transparent,
          border: Border.all(
            color: colors.isJelly
                ? Color.alphaBlend(colors.line, colors.glassLine)
                : colors.line,
          ),
          boxShadow: filled
              ? <BoxShadow>[
                  BoxShadow(
                    color: colors.shadowSoft,
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Icon(icon, size: iconSize, color: colors.inkSoft),
      ),
    );
    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}
