import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'kesong_pressable.dart';

/// 主按钮。
class KesongPrimaryButton extends StatelessWidget {
  const KesongPrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.expand = true,
    this.enabled = true,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool expand;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final isEnabled = enabled && onTap != null;
    final jelly = colors.isJelly;
    final dim = isEnabled ? 1.0 : 0.35;

    final button = KesongPressable(
      onTap: isEnabled ? onTap : null,
      scale: 0.96,
      child: AnimatedContainer(
        duration: KesongMotion.normal,
        curve: KesongMotion.standard,
        height: KesongTouch.comfortable,
        constraints: BoxConstraints(minWidth: expand ? double.infinity : 120),
        padding: const EdgeInsets.symmetric(horizontal: KesongSpace.xl),
        decoration: BoxDecoration(
          color: jelly
              ? null
              : (isEnabled
                    ? colors.accentInk
                    : colors.accentInk.withValues(alpha: 0.35)),
          gradient: jelly
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    colors.accent2.withValues(alpha: dim),
                    colors.accent.withValues(alpha: dim),
                  ],
                )
              : null,
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: jelly
              ? Border.all(color: colors.glassShineAt(0.45 * dim))
              : null,
          boxShadow: isEnabled
              ? <BoxShadow>[
                  BoxShadow(
                    color: (jelly ? colors.accent : colors.accentInk)
                        .withValues(alpha: jelly ? 0.34 : 0.24),
                    blurRadius: jelly ? 22 : 18,
                    offset: Offset(0, jelly ? 10 : 8),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(icon, size: 19, color: colors.onAccent),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.onAccent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return SizedBox(width: expand ? double.infinity : null, child: button);
  }
}

/// 次级按钮：透明底 + 细描边。
class KesongGhostButton extends StatelessWidget {
  const KesongGhostButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.expand = false,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final button = KesongPressable(
      onTap: onTap,
      scale: 0.96,
      child: Container(
        height: KesongTouch.comfortable,
        constraints: BoxConstraints(minWidth: expand ? double.infinity : 96),
        padding: const EdgeInsets.symmetric(horizontal: KesongSpace.xl),
        decoration: BoxDecoration(
          color: colors.isJelly ? colors.surface : colors.surfaceAt(0.6),
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: Border.all(
            color: colors.isJelly
                ? Color.alphaBlend(colors.line, colors.glassLine)
                : colors.line,
          ),
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(icon, size: 18, color: colors.inkSoft),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(color: colors.ink),
              ),
            ),
          ],
        ),
      ),
    );
    return SizedBox(width: expand ? double.infinity : null, child: button);
  }
}
