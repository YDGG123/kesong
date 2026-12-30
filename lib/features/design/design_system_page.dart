import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_logo_mark.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';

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
    final colors = KesongColors.of(context);

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  12,
                  KesongGutter.page,
                  0,
                ),
                child: KesongPageHeader(
                  title: '设计系统',
                  subtitle: '可颂音乐的视觉与交互底座',
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.lg,
                    KesongGutter.page,
                    KesongSpace.huge,
                  ),
                  children: <Widget>[
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: KesongLogoMark(size: 64),
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    Text(
                      colors.isJelly
                          ? '青提汽水 · 柔光玻璃 · 轻动效'
                          : '奶油珊瑚 · 圆润可爱 · 轻动效',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.inkSoft,
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xl),
                    const _Label('色彩令牌'),
                    KesongCard(
                      padding: const EdgeInsets.all(KesongSpace.md),
                      child: Wrap(
                        spacing: KesongSpace.sm,
                        runSpacing: KesongSpace.sm,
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
                    const SizedBox(height: KesongSpace.lg),
                    const _Label('文字层级'),
                    KesongCard(
                      padding: const EdgeInsets.all(KesongSpace.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '可颂音乐，耳朵的小面包房',
                            style: theme.textTheme.headlineMedium,
                          ),
                          const SizedBox(height: KesongSpace.xs),
                          Text(
                            '分区标题 Title Large',
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: KesongSpace.xs),
                          Text(
                            '正文 Body Large：把好听的歌留在身边。',
                            style: theme.textTheme.bodyLarge,
                          ),
                          const SizedBox(height: KesongSpace.xs),
                          Text(
                            '说明 Body Small：浅色是奶油珊瑚，深色是暖褐。',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KesongSpace.lg),
                    const _Label('按钮与选择'),
                    Wrap(
                      spacing: KesongSpace.sm,
                      runSpacing: KesongSpace.sm,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        KesongPrimaryButton(
                          label: '主按钮',
                          icon: Icons.play_arrow_rounded,
                          expand: false,
                          onTap: () {},
                        ),
                        KesongGhostButton(label: '次按钮', onTap: () {}),
                      ],
                    ),
                    const SizedBox(height: KesongSpace.md),
                    Wrap(
                      spacing: KesongSpace.xs,
                      runSpacing: KesongSpace.xs,
                      children: <Widget>[
                        for (var i = 0; i < 3; i++)
                          KesongPillChip(
                            label: const <String>['全部', '酷狗', 'QQ'][i],
                            selected: _chipIndex == i,
                            icon: i == 0 ? Icons.layers_rounded : null,
                            dense: true,
                            onTap: () => setState(() => _chipIndex = i),
                          ),
                      ],
                    ),
                    const SizedBox(height: KesongSpace.lg),
                    const _Label('圆角阶梯'),
                    KesongCard(
                      padding: const EdgeInsets.all(KesongSpace.md),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          for (final (label, radius)
                              in const <(String, double)>[
                                ('12', KesongRadius.sm),
                                ('16', KesongRadius.md),
                                ('22', KesongRadius.lg),
                                ('28', KesongRadius.xl),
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
                    const SizedBox(height: KesongSpace.lg),
                    const _Label('加载态 · 骨架屏'),
                    KesongCard(
                      padding: const EdgeInsets.all(KesongSpace.md),
                      child: Row(
                        children: <Widget>[
                          const KesongSkeleton(
                            width: 52,
                            height: 52,
                            shape: BoxShape.circle,
                          ),
                          const SizedBox(width: KesongSpace.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: const <Widget>[
                                KesongSkeleton(width: 140, height: 14),
                                SizedBox(height: 8),
                                KesongSkeleton(height: 12),
                                SizedBox(height: 6),
                                KesongSkeleton(width: 120, height: 12),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KesongSpace.lg),
                    const _Label('空状态'),
                    KesongCard(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: KesongStateView(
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
    final colors = KesongColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(
        left: KesongSpace.xs,
        bottom: KesongSpace.xs,
      ),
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
    final colors = KesongColors.of(context);
    return SizedBox(
      width: 152,
      child: Row(
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(KesongRadius.sm),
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
