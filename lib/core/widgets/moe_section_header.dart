import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'moe_pressable.dart';

/// 分区标题：主标题（可选副标题）+ 右侧文字操作。
class MoeSectionHeader extends StatelessWidget {
  const MoeSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: MoeSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleLarge),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          ?trailing,
          if (actionLabel != null && onAction != null)
            MoePressable(
              onTap: onAction,
              scale: 0.95,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: MoeSpace.xxs,
                  vertical: MoeSpace.xxs,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      actionLabel!,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.accentInk,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: colors.accentInk,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
