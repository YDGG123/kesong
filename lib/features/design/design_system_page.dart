import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/moe_background.dart';
import '../../core/widgets/moe_buttons.dart';
import '../../core/widgets/moe_card.dart';
import '../../core/widgets/moe_logo_mark.dart';
import '../../core/widgets/moe_page_header.dart';
import '../../core/widgets/moe_pill_chip.dart';
import '../../core/widgets/moe_skeleton.dart';
import '../../core/widgets/moe_state_view.dart';

/// 设计系统总览：给开发和验收对照用，也是 M0 的可视化验收页。
class DesignSystemPage extends StatefulWidget {
  const DesignSystemPage({super.key});

  @override
  State<DesignSystemPage> createState() => _DesignSystemPageState();
}

class _DesignSystemPageState extends State<DesignSystemPage> {
  int _chipIndex = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);

    return Scaffold(
      backgroundColor: colors.bg,
      body: MoeBackground(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.fromLTRB(
                  MoeGutter.page,
                  12,
                  MoeGutter.page,
                  0,
                ),
                child: MoePageHeader(title: '设计系统', subtitle: '可颂的视觉与交互底座'),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    MoeGutter.page,
                    MoeSpace.lg,
                    MoeGutter.page,
                    MoeSpace.huge,
                  ),
                  children: <Widget>[
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: MoeLogoMark(size: 64),
                    ),
                    const SizedBox(height: MoeSpace.sm),
                    Text(
                      colors.isJelly
                          ? '青提汽水 · 柔光玻璃 · 轻动效'
                          : '奶油珊瑚 · 圆润可爱 · 轻动效',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.inkSoft,
                      ),
                    ),
                    const SizedBox(height: MoeSpace.xl),
                    const _Label('色彩令牌'),
                    MoeCard(
                      padding: const EdgeInsets.all(MoeSpace.md),
                      child: Wrap(
                        spacing: MoeSpace.sm,
                        runSpacing: MoeSpace.sm,
                        children: <Widget>[
                          _Swatch(name: '背景 bg', color: colors.bg),
                          _Swatch(name: '卡片 surface', color: colors.surface),
                          _Swatch(name: '主色 accent', color: colors.accent),
                          _Swatch(name: '文字强调', color: colors.accentInk),
                          _Swatch(name: '正文 ink', color: colors.ink),
                          _Swatch(name: '鼠尾草 sage', color: colors.sage),
                        ],
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _Label('文字层级'),
                    MoeCard(
                      padding: const EdgeInsets.all(MoeSpace.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '可颂，耳朵的小面包房',
                            style: theme.textTheme.headlineMedium,
                          ),
                          const SizedBox(height: MoeSpace.xs),
                          Text(
                            '分区标题 Title Large',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: MoeSpace.xs),
                          Text(
                            '正文 Body Large：把好听的歌留在身边。',
                            style: theme.textTheme.bodyLarge,
                          ),
                          const SizedBox(height: MoeSpace.xs),
                          Text(
                            '说明 Body Small：浅色是奶油珊瑚，深色是暖褐。',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _Label('按钮与选择'),
                    Wrap(
                      spacing: MoeSpace.sm,
                      runSpacing: MoeSpace.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        MoePrimaryButton(
                          label: '主按钮',
                          icon: Icons.play_arrow_rounded,
                          expand: false,
                          onTap: () {},
                        ),
                        MoeGhostButton(label: '次按钮', onTap: () {}),
                      ],
                    ),
                    const SizedBox(height: MoeSpace.md),
                    Wrap(
                      spacing: MoeSpace.xs,
                      runSpacing: MoeSpace.xs,
                      children: <Widget>[
                        for (var i = 0; i < 3; i++)
                          MoePillChip(
                            label: const <String>['全部', '酷狗', 'QQ'][i],
                            selected: _chipIndex == i,
                            icon: i == 0 ? Icons.layers_rounded : null,
                            dense: true,
                            onTap: () => setState(() => _chipIndex = i),
                          ),
                      ],
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _Label('圆角阶梯'),
                    MoeCard(
                      padding: const EdgeInsets.all(MoeSpace.md),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          for (final (label, radius)
                              in const <(String, double)>[
                                ('12', MoeRadius.sm),
                                ('16', MoeRadius.md),
                                ('22', MoeRadius.lg),
                                ('28', MoeRadius.xl),
                              ])
                            Column(
                              children: <Widget>[
                                Container(
                                  width: 52,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: colors.accentSoft,
                                    borderRadius: BorderRadius.circular(radius),
                                    border: Border.all(color: colors.line),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(label, style: theme.textTheme.bodySmall),
                              ],
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _Label('加载态 · 骨架屏'),
                    MoeCard(
                      padding: const EdgeInsets.all(MoeSpace.md),
                      child: Row(
                        children: <Widget>[
                          const MoeSkeleton(
                            width: 52,
                            height: 52,
                            shape: BoxShape.circle,
                          ),
                          const SizedBox(width: MoeSpace.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: const <Widget>[
                                MoeSkeleton(width: 140, height: 14),
                                SizedBox(height: 8),
                                MoeSkeleton(height: 12),
                                SizedBox(height: 6),
                                MoeSkeleton(width: 120, height: 12),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _Label('空状态'),
                    MoeCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: MoeStateView(
                        compact: true,
                        icon: Icons.auto_awesome_rounded,
                        title: '这里还没有内容',
                        message: '每个页面都会用同一套空状态、错误与断网提示。',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: MoeSpace.xs, bottom: MoeSpace.xs),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: colors.muted, letterSpacing: 0.6),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.name, required this.color});

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    return SizedBox(
      width: 152,
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(MoeRadius.sm),
              border: Border.all(color: colors.line),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}
