import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/moe_background.dart';
import '../../core/widgets/moe_card.dart';
import '../../core/widgets/moe_mascot.dart';
import '../../core/widgets/moe_page_header.dart';
import '../../core/widgets/moe_pill_chip.dart';
import '../../core/widgets/moe_pressable.dart';
import '../player/player_controller.dart';
import '../player/widgets/cover_art.dart';
import '../player/widgets/mini_player.dart';
import 'account_controller.dart';
import 'fm_controller.dart';

/// 私人 FM：先选频道、再开播；开播后自动续队列，所有推荐都过最近听过窗口。
class FmPage extends ConsumerWidget {
  const FmPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    final fm = ref.watch(fmControllerProvider);
    final controller = ref.read(fmControllerProvider.notifier);
    final account = ref.watch(accountControllerProvider);
    final player = ref.watch(playerControllerProvider);
    final hasPlayer = player.hasTrack;
    final current = player.track;

    return Scaffold(
      backgroundColor: colors.bg,
      body: MoeBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  MoeGutter.page,
                  12,
                  MoeGutter.page,
                  0,
                ),
                child: MoePageHeader(
                  title: '私人 FM',
                  subtitle: fm.active
                      ? '正在为你连续播 · 已加载 ${fm.loaded} 首'
                      : '选一个频道，再点开始收听',
                  trailing: fm.active
                      ? MoePillChip(
                          label: '换一批',
                          selected: false,
                          dense: true,
                          icon: Icons.shuffle_rounded,
                          onTap: fm.loading ? () {} : controller.nextStation,
                        )
                      : null,
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    MoeGutter.page,
                    MoeSpace.lg,
                    MoeGutter.page,
                    hasPlayer ? 214 : 120,
                  ),
                  children: <Widget>[
                    _HeroCard(
                      mode: fm,
                      currentTitle: fm.active ? current?.title : null,
                      currentArtist: fm.active ? current?.artist : null,
                      currentCover: fm.active ? current?.cover : null,
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    Text('为你推荐', style: theme.textTheme.titleSmall),
                    const SizedBox(height: MoeSpace.xs),
                    Wrap(
                      spacing: MoeSpace.xs,
                      runSpacing: MoeSpace.xs,
                      children: <Widget>[
                        for (final mode in FmMode.values.where(
                          (m) => m.group == 'you',
                        ))
                          MoePillChip(
                            label: mode.label,
                            icon: mode == FmMode.normal
                                ? Icons.favorite_rounded
                                : Icons.explore_outlined,
                            selected: fm.mode == mode,
                            onTap: () => controller.selectMode(mode),
                          ),
                      ],
                    ),
                    const SizedBox(height: MoeSpace.md),
                    Text('官方频道', style: theme.textTheme.titleSmall),
                    const SizedBox(height: MoeSpace.xs),
                    Wrap(
                      spacing: MoeSpace.xs,
                      runSpacing: MoeSpace.xs,
                      children: <Widget>[
                        for (final mode in FmMode.values.where(
                          (m) => m.group == 'official',
                        ))
                          MoePillChip(
                            label: mode.label,
                            icon: mode == FmMode.vip
                                ? Icons.workspace_premium_rounded
                                : mode == FmMode.hot
                                ? Icons.local_fire_department_rounded
                                : Icons.auto_awesome_rounded,
                            selected: fm.mode == mode,
                            onTap: () => controller.selectMode(mode),
                          ),
                      ],
                    ),
                    const SizedBox(height: MoeSpace.sm),
                    Text(
                      fm.mode.hint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                    if (fm.note != null) ...<Widget>[
                      const SizedBox(height: MoeSpace.sm),
                      _Notice(text: fm.note!, colors: colors, theme: theme),
                    ],
                    if (fm.error != null) ...<Widget>[
                      const SizedBox(height: MoeSpace.sm),
                      _Notice(
                        text: fm.error!,
                        colors: colors,
                        theme: theme,
                        error: true,
                      ),
                    ],
                    if (!account.isLoggedIn) ...<Widget>[
                      const SizedBox(height: MoeSpace.md),
                      MoeCard(
                        padding: const EdgeInsets.all(MoeSpace.md),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.lock_outline_rounded,
                              color: colors.accentInk,
                            ),
                            const SizedBox(width: MoeSpace.sm),
                            Expanded(
                              child: Text(
                                '私人 FM 需要登录酷狗账号，推荐会跟着你的口味走。',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.inkSoft,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: MoeSpace.lg),
                    _HowItWorks(colors: colors, theme: theme),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: hasPlayer
          ? const SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: MiniPlayer(),
              ),
            )
          : null,
    );
  }
}

class _HeroCard extends ConsumerWidget {
  const _HeroCard({
    required this.mode,
    this.currentTitle,
    this.currentArtist,
    this.currentCover,
  });

  final FmState mode;
  final String? currentTitle;
  final String? currentArtist;
  final String? currentCover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    final fm = ref.watch(fmControllerProvider);
    final controller = ref.read(fmControllerProvider.notifier);
    final player = ref.watch(playerControllerProvider);
    final isPlayingFm = fm.active && player.queueOrigin == 'fm';

    return MoeCard(
      padding: const EdgeInsets.all(MoeSpace.lg),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: colors.isJelly
            ? <Color>[
                colors.sageStart,
                colors.coolStart.withValues(alpha: 0.75),
                colors.warmStart.withValues(alpha: 0.65),
              ]
            : <Color>[colors.coolStart, colors.coolEnd],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            height: 190,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                // 极光玻璃环里的电台酥酥。
                Container(
                  width: 166,
                  height: 166,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[
                        colors.glassShine,
                        colors.glass.withValues(alpha: 0.72),
                        colors.surfaceAt(0.55),
                      ],
                    ),
                    border: Border.all(color: colors.glassLine, width: 1.4),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: colors.accent.withValues(alpha: 0.22),
                        blurRadius: 34,
                        offset: const Offset(0, 12),
                      ),
                      BoxShadow(
                        color: colors.shadowSoft,
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                ),
                ClipOval(
                  child: SizedBox(
                    width: 150,
                    height: 150,
                    child: const MoeMascot(
                      pose: MoeMascotPose.radio,
                      size: 150,
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  top: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceAt(0.82),
                      borderRadius: BorderRadius.circular(MoeRadius.pill),
                      border: Border.all(
                        color: colors.isJelly
                            ? colors.glassLine
                            : colors.lineSoft,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 14,
                          color: colors.accentInk,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          fm.active ? '正在为你挑选' : '先选频道，再开播',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.accentInk,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${fm.mode.label} FM',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            isPlayingFm && currentTitle != null
                ? '$currentTitle${currentArtist != null ? ' · $currentArtist' : ''}'
                : fm.mode.hint,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
          ),
          const SizedBox(height: MoeSpace.lg),
          Row(
            children: <Widget>[
              Expanded(
                child: MoePressable(
                  onTap: fm.loading
                      ? null
                      : () async {
                          if (fm.active && player.queueOrigin == 'fm') {
                            context.push('/player');
                          } else {
                            await controller.start();
                          }
                        },
                  scale: 0.97,
                  child: Container(
                    height: MoeTouch.comfortable,
                    decoration: BoxDecoration(
                      color: colors.accentInk,
                      borderRadius: BorderRadius.circular(MoeRadius.pill),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        if (fm.loading)
                          SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: colors.onAccent,
                            ),
                          )
                        else
                          Icon(
                            fm.active && player.queueOrigin == 'fm'
                                ? Icons.open_in_full_rounded
                                : Icons.play_arrow_rounded,
                            color: colors.onAccent,
                            size: 20,
                          ),
                        const SizedBox(width: 6),
                        Text(
                          fm.loading
                              ? '正在领歌…'
                              : fm.active && player.queueOrigin == 'fm'
                              ? '打开播放页'
                              : (fm.active ? '重新开播' : '开始收听'),
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.onAccent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (fm.active && currentCover != null) ...<Widget>[
                const SizedBox(width: MoeSpace.sm),
                MoeCoverArt(cover: currentCover, size: 46, radius: 12),
              ],
            ],
          ),
          const SizedBox(height: MoeSpace.sm),
          Text(
            '选台和开播分开 · 开播后自动连着为你播',
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.text,
    required this.colors,
    required this.theme,
    this.error = false,
  });

  final String text;
  final MoeColors colors;
  final ThemeData theme;
  final bool error;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MoeSpace.sm,
        vertical: MoeSpace.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(MoeRadius.md),
        border: Border.all(color: colors.line),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            error
                ? Icons.info_outline_rounded
                : Icons.tips_and_updates_outlined,
            size: 16,
            color: error ? colors.danger : colors.accentInk,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: error ? colors.danger : colors.inkSoft,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks({required this.colors, required this.theme});

  final MoeColors colors;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    const rows = <(IconData, String, String)>[
      (Icons.auto_awesome_rounded, '边放边领', '每切一首都会把上一首听了多久回传给推荐，快放完自动补下一批。'),
      (Icons.filter_alt_outlined, '不重复', '最近 240 首会在本地记成去重窗口，同一首短期内不会再推。'),
      (Icons.swap_horiz_rounded, '随时换台', '频道选择和开播分开；点「换一批」才会丢掉当前 FM 队列重新领歌。'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('FM 是怎么工作的', style: theme.textTheme.titleSmall),
        const SizedBox(height: MoeSpace.xs),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colors.surfaceSoft,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(row.$1, size: 17, color: colors.accentInk),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(row.$2, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 1),
                      Text(
                        row.$3,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
