import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'kesong_buttons.dart';
import 'kesong_mascot.dart';

/// 空状态 / 错误 / 待接入等页面状态的统一呈现。
class KesongStateView extends StatelessWidget {
  const KesongStateView({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.secondaryActionIcon,
    this.compact = false,
    this.mascot,
  });

  final IconData icon;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? actionIcon;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final IconData? secondaryActionIcon;
  final bool compact;

  /// 指定后使用酥酥对应姿态替代图标插画；不传保持原圆形图标。
  final KesongMascotPose? mascot;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: KesongSpace.xl,
          vertical: compact ? KesongSpace.lg : KesongSpace.xxl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (mascot != null)
              KesongMascot(pose: mascot!, size: compact ? 72 : 108)
            else
              _KesongStateArt(icon: icon, compact: compact),
            SizedBox(height: compact ? KesongSpace.md : KesongSpace.lg),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            if (message != null) ...<Widget>[
              const SizedBox(height: KesongSpace.xs),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.inkSoft,
                  height: 1.55,
                ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...<Widget>[
              const SizedBox(height: KesongSpace.lg),
              KesongPrimaryButton(
                label: actionLabel!,
                icon: actionIcon,
                onTap: onAction,
                expand: false,
              ),
            ],
            if (secondaryActionLabel != null &&
                onSecondaryAction != null) ...<Widget>[
              const SizedBox(height: KesongSpace.sm),
              KesongGhostButton(
                label: secondaryActionLabel!,
                icon: secondaryActionIcon,
                onTap: onSecondaryAction,
                expand: false,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _KesongStateArt extends StatelessWidget {
  const _KesongStateArt({required this.icon, required this.compact});

  final IconData icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    // 琉璃果冻用青提色晕替代奶油暖色，深色下不会混出泥褐色。
    final artStart = colors.isJelly
        ? Color.alphaBlend(
            colors.accent.withValues(alpha: dark ? 0.38 : 0.24),
            colors.accentSoft,
          )
        : colors.warmStart.withValues(alpha: 0.85);
    final size = compact ? 64.0 : 88.0;
    return SizedBox(
      width: size + 20,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: <Widget>[
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[artStart, colors.accentSoft],
              ),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: compact ? 28 : 36, color: colors.accentInk),
          ),
          Positioned(
            right: 0,
            top: 4,
            child: Container(
              width: compact ? 12 : 16,
              height: compact ? 12 : 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.sage.withValues(alpha: 0.65),
              ),
            ),
          ),
          Positioned(
            left: 2,
            bottom: 10,
            child: Container(
              width: compact ? 8 : 10,
              height: compact ? 8 : 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.accent.withValues(alpha: 0.35),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
