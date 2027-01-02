import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'kesong_icon_button.dart';

/// 二级页面顶部栏：返回按钮 + 标题（可选副标题）+ 右侧操作。
class KesongPageHeader extends StatelessWidget {
  const KesongPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onBack,
    this.showBack = true,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onBack;

  /// 作为底栏一级页面时隐藏返回按钮（例如「本地」Tab）。
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);

    void handleBack() {
      if (onBack != null) {
        onBack!();
        return;
      }
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/search');
      }
    }

    return Row(
      children: <Widget>[
        if (showBack) ...<Widget>[
          KesongIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            tooltip: '返回',
            iconSize: 17,
            onTap: handleBack,
          ),
          const SizedBox(width: KesongSpace.sm),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: theme.textTheme.titleLarge,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 1),
                Text(
                  subtitle!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}
