import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'kesong_pressable.dart';

/// 圆角胶囊筛选项（音源筛选、历史关键词等）。
class KesongPillChip extends StatelessWidget {
  const KesongPillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.icon,
    this.dense = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final IconData? icon;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final jelly = colors.isJelly;
    final fg = selected
        ? (jelly ? colors.onAccent : colors.accentInk)
        : colors.inkSoft;
    final bg = selected
        ? (jelly ? colors.accent : colors.accentSoft)
        : colors.surface;

    return KesongPressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: 0.95,
      // 视觉保持紧凑胶囊，但整块触控区域始终不少于 44pt。
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: KesongTouch.minTarget,
          minWidth: KesongTouch.minTarget,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: AnimatedContainer(
            duration: KesongMotion.normal,
            curve: KesongMotion.emphasized,
            constraints: BoxConstraints(minHeight: dense ? 34 : 38),
            padding: EdgeInsets.symmetric(
              horizontal: dense ? KesongSpace.sm : KesongSpace.md,
              vertical: dense ? 6 : 8,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(KesongRadius.pill),
              border: Border.all(
                color: selected
                    ? (jelly
                          ? colors.accent
                          : colors.accent.withValues(alpha: 0.35))
                    : (jelly
                          ? Color.alphaBlend(colors.line, colors.glassLine)
                          : colors.line),
              ),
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
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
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
