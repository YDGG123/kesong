import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_image_cache.dart';
import '../../core/widgets/kesong_image_headers.dart';
import '../../core/widgets/kesong_network_image.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../player/player_controller.dart';
import '../player/widgets/cover_art.dart';
import '../player/widgets/mini_player.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
import 'active_account.dart';
import 'fm_controller.dart';
import '../../core/diagnostics/kesong_navigation_log.dart';
import '../player/widgets/player_sheets.dart';

/// 私人 FM：先选频道、再开播；开播后自动续队列，所有推荐都过最近听过窗口。
class FmPage extends ConsumerWidget {
  const FmPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fm = ref.watch(fmControllerProvider);
    final controller = ref.read(fmControllerProvider.notifier);
    final activeAccount = ref.watch(activeAccountProvider);
    final account = activeAccount.state;
    final player = ref.watch(playerControllerProvider);
    final hasPlayer = player.hasTrack;
    final current = player.track;
    final isKugouSource = activeAccount.sourceId == kCloudAccountSourceId;

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        ref,
        colors: colors,
        theme: theme,
        fm: fm,
        controller: controller,
        activeAccount: activeAccount,
        account: account,
        player: player,
        isKugouSource: isKugouSource,
      );
    }

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  12,
                  KesongGutter.page,
                  0,
                ),
                child: KesongPageHeader(
                  title: isKugouSource ? '私人 FM' : fm.mode.label,
                  subtitle: fm.active
                      ? '正在为你连续播 · 已加载 ${fm.loaded} 首'
                      : isKugouSource
                      ? '选一个频道，再点开始收听'
                      : fm.hasOptions
                      ? '选个听歌模式或风格场景，点一下开播'
                      : '点开始收听，就会连着为你播',
                  trailing: fm.active
                      ? KesongPillChip(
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
                    KesongGutter.page,
                    KesongSpace.lg,
                    KesongGutter.page,
                    hasPlayer ? 214 : 120,
                  ),
                  children: <Widget>[
                    _HeroCard(
                      mode: fm,
                      directEntry: !isKugouSource,
                      currentTitle: fm.active ? current?.title : null,
                      currentArtist: fm.active ? current?.artist : null,
                      currentCover: fm.active ? current?.cover : null,
                    ),
                    const SizedBox(height: KesongSpace.lg),
                    if (!isKugouSource && fm.optionsLoading) ...<Widget>[
                      _LoadingOptions(colors: colors, theme: theme),
                      const SizedBox(height: KesongSpace.lg),
                    ],
                    if (!isKugouSource &&
                        !fm.optionsLoading &&
                        fm.optionsError != null) ...<Widget>[
                      _Notice(
                        text: '听歌模式和风格场景暂时没加载出来，先按默认推荐来。',
                        colors: colors,
                        theme: theme,
                        error: true,
                        actionLabel: '重试',
                        onAction: controller.reloadOptions,
                      ),
                      const SizedBox(height: KesongSpace.lg),
                    ],
                    if (!isKugouSource &&
                        !fm.optionsLoading &&
                        fm.optionsError == null &&
                        fm.hasOptions) ...<Widget>[
                      _GuessOptionsSection(fm: fm),
                      const SizedBox(height: KesongSpace.lg),
                    ],
                    if (isKugouSource) ...<Widget>[
                      Text('为你推荐', style: theme.textTheme.titleSmall),
                      const SizedBox(height: KesongSpace.xs),
                      Wrap(
                        spacing: KesongSpace.xs,
                        runSpacing: KesongSpace.xs,
                        children: <Widget>[
                          for (final mode in FmMode.values.where(
                            (m) => m.group == 'you',
                          ))
                            KesongPillChip(
                              label: mode.label,
                              icon: mode == FmMode.normal
                                  ? Icons.favorite_rounded
                                  : Icons.explore_outlined,
                              selected: fm.mode == mode,
                              onTap: () => controller.selectMode(mode),
                            ),
                        ],
                      ),
                      const SizedBox(height: KesongSpace.md),
                      Text('官方频道', style: theme.textTheme.titleSmall),
                      const SizedBox(height: KesongSpace.xs),
                      Wrap(
                        spacing: KesongSpace.xs,
                        runSpacing: KesongSpace.xs,
                        children: <Widget>[
                          for (final mode in FmMode.values.where(
                            (m) => m.group == 'official',
                          ))
                            KesongPillChip(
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
                      const SizedBox(height: KesongSpace.sm),
                    ],
                    if (isKugouSource ||
                        (!fm.optionsLoading &&
                            fm.optionsError == null &&
                            !fm.hasOptions))
                      Text(
                        fm.mode.hint,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    if (fm.note != null) ...<Widget>[
                      const SizedBox(height: KesongSpace.sm),
                      _Notice(text: fm.note!, colors: colors, theme: theme),
                    ],
                    if (fm.error != null) ...<Widget>[
                      const SizedBox(height: KesongSpace.sm),
                      _Notice(
                        text: fm.error!,
                        colors: colors,
                        theme: theme,
                        error: true,
                      ),
                    ],
                    if (!account.isLoggedIn) ...<Widget>[
                      const SizedBox(height: KesongSpace.md),
                      KesongCard(
                        padding: const EdgeInsets.all(KesongSpace.md),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.lock_outline_rounded,
                              color: colors.accentInk,
                            ),
                            const SizedBox(width: KesongSpace.sm),
                            Expanded(
                              child: Text(
                                isKugouSource
                                    ? '私人 FM 需要登录酷狗账号，推荐会跟着你的口味走。'
                                    : '${fm.mode.label}需要登录${activeAccount.sourceName}账号，推荐会跟着你的口味走。',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.inkSoft,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: KesongSpace.lg),
                    _HowItWorks(
                      colors: colors,
                      theme: theme,
                      kugouStyle: isKugouSource,
                      optionsStyle: !isKugouSource && fm.hasOptions,
                    ),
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

  Widget _buildLandscape(
    BuildContext context,
    WidgetRef ref, {
    required KesongColors colors,
    required ThemeData theme,
    required FmState fm,
    required FmController controller,
    required ActiveAccount activeAccount,
    required dynamic account,
    required PlayerState player,
    required bool isKugouSource,
  }) {
    final current = player.track;
    final isPlayingFm = fm.active && player.queueOrigin == 'fm';
    final isBusy = fm.loading || fm.optionsLoading;
    final selectedOption = fm.selectedOption;
    final isLoggedIn = account.isLoggedIn as bool;
    final title = isKugouSource ? '私人 FM' : fm.mode.label;
    final subtitle = fm.active
        ? '正在为你连续播 · 已加载 ${fm.loaded} 首'
        : isKugouSource
        ? '选一个频道，再点开始收听'
        : fm.hasOptions
        ? '选个听歌模式或风格场景，点一下开播'
        : '点开始收听，就会连着为你播';
    final actionLabel = fm.optionsLoading
        ? '正在加载玩法…'
        : fm.loading
        ? '正在领歌…'
        : isPlayingFm
        ? '打开播放页'
        : (fm.active ? '重新开播' : '开始收听');
    final caption = isPlayingFm && current != null
        ? '${current.title}${current.artist.isNotEmpty ? ' · ${current.artist}' : ''}'
        : selectedOption != null
        ? selectedOption.name
        : fm.mode.hint;

    final left = SingleChildScrollView(
      child: Column(
        children: <Widget>[
          KesongCard(
            padding: const EdgeInsets.all(KesongSpace.md),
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
                Center(
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.surfaceAt(0.72),
                      border: Border.all(color: colors.glassLine, width: 1.2),
                    ),
                    child: ClipOval(
                      child: const KesongMascot(
                        pose: KesongMascotPose.radio,
                        size: 68,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: KesongSpace.xs),
                Text(
                  fm.active
                      ? '正在为你挑选'
                      : !isKugouSource
                      ? '为你连续挑选'
                      : '先选频道，再开播',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  !isKugouSource ? fm.mode.label : '${fm.mode.label} FM',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: KesongSpace.sm),
                KesongPrimaryButton(
                  key: const ValueKey<String>('fm-landscape-main-action'),
                  label: actionLabel,
                  icon: isPlayingFm
                      ? Icons.open_in_full_rounded
                      : Icons.play_arrow_rounded,
                  onTap: isBusy
                      ? null
                      : () async {
                          if (isPlayingFm) {
                            await openKesongPlayer<void>(context, 'fm_page');
                          } else {
                            await controller.start();
                          }
                        },
                ),
                const SizedBox(height: KesongSpace.xs),
                Text(
                  !isKugouSource && fm.hasOptions
                      ? '点模式或风格场景直接开播 · 开播后自动连着播'
                      : '选台和开播分开 · 开播后自动连着为你播',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.muted,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
          if (fm.note != null) ...<Widget>[
            const SizedBox(height: KesongSpace.xs),
            _Notice(text: fm.note!, colors: colors, theme: theme),
          ],
          if (fm.error != null) ...<Widget>[
            const SizedBox(height: KesongSpace.xs),
            _Notice(text: fm.error!, colors: colors, theme: theme, error: true),
          ],
        ],
      ),
    );

    return KesongLandscapeSecondaryPage(
      title: title,
      subtitle: subtitle,
      actions: <Widget>[
        if (fm.active)
          KesongLandscapeActionPill(
            key: const ValueKey<String>('fm-landscape-next-station'),
            label: '换一批',
            icon: Icons.shuffle_rounded,
            onTap: fm.loading ? null : controller.nextStation,
          ),
      ],
      leftWidth: 244,
      left: left,
      child: ListView(
        key: const ValueKey<String>('fm-landscape-content'),
        padding: const EdgeInsets.only(bottom: 4),
        children: <Widget>[
          if (!isKugouSource && fm.optionsLoading) ...<Widget>[
            _LoadingOptions(colors: colors, theme: theme),
            const SizedBox(height: KesongSpace.sm),
          ],
          if (!isKugouSource &&
              !fm.optionsLoading &&
              fm.optionsError != null) ...<Widget>[
            _Notice(
              text: '听歌模式和风格场景暂时没加载出来，先按默认推荐来。',
              colors: colors,
              theme: theme,
              error: true,
              actionLabel: '重试',
              onAction: controller.reloadOptions,
            ),
            const SizedBox(height: KesongSpace.sm),
          ],
          if (!isKugouSource &&
              !fm.optionsLoading &&
              fm.optionsError == null &&
              fm.hasOptions) ...<Widget>[
            _GuessOptionsSection(fm: fm),
            const SizedBox(height: KesongSpace.sm),
          ],
          if (isKugouSource) ...<Widget>[
            Text('为你推荐', style: theme.textTheme.titleSmall),
            const SizedBox(height: KesongSpace.xs),
            Wrap(
              spacing: KesongSpace.xs,
              runSpacing: KesongSpace.xs,
              children: <Widget>[
                for (final mode in FmMode.values.where((m) => m.group == 'you'))
                  KesongPillChip(
                    label: mode.label,
                    icon: mode == FmMode.normal
                        ? Icons.favorite_rounded
                        : Icons.explore_outlined,
                    selected: fm.mode == mode,
                    onTap: () => controller.selectMode(mode),
                  ),
              ],
            ),
            const SizedBox(height: KesongSpace.sm),
            Text('官方频道', style: theme.textTheme.titleSmall),
            const SizedBox(height: KesongSpace.xs),
            Wrap(
              spacing: KesongSpace.xs,
              runSpacing: KesongSpace.xs,
              children: <Widget>[
                for (final mode in FmMode.values.where(
                  (m) => m.group == 'official',
                ))
                  KesongPillChip(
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
            const SizedBox(height: KesongSpace.sm),
          ],
          if (isKugouSource ||
              (!fm.optionsLoading && fm.optionsError == null && !fm.hasOptions))
            Text(
              fm.mode.hint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                fontSize: 11,
              ),
            ),
          if (!isLoggedIn) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            KesongCard(
              padding: const EdgeInsets.all(KesongSpace.sm),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 18,
                    color: colors.accentInk,
                  ),
                  const SizedBox(width: KesongSpace.xs),
                  Expanded(
                    child: Text(
                      isKugouSource
                          ? '私人 FM 需要登录酷狗账号，推荐会跟着你的口味走。'
                          : '${fm.mode.label}需要登录${activeAccount.sourceName}账号，推荐会跟着你的口味走。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.inkSoft,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: KesongSpace.sm),
          _HowItWorks(
            colors: colors,
            theme: theme,
            kugouStyle: isKugouSource,
            optionsStyle: !isKugouSource && fm.hasOptions,
          ),
        ],
      ),
    );
  }
}

class _HeroCard extends ConsumerWidget {
  const _HeroCard({
    required this.mode,
    this.directEntry = false,
    this.currentTitle,
    this.currentArtist,
    this.currentCover,
  });

  final FmState mode;
  final bool directEntry;
  final String? currentTitle;
  final String? currentArtist;
  final String? currentCover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fm = ref.watch(fmControllerProvider);
    final controller = ref.read(fmControllerProvider.notifier);
    final player = ref.watch(playerControllerProvider);
    final isPlayingFm = fm.active && player.queueOrigin == 'fm';
    final isBusy = fm.loading || fm.optionsLoading;
    final selectedOption = fm.selectedOption;

    return KesongCard(
      padding: const EdgeInsets.all(KesongSpace.lg),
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
                        colors.glassAt(0.72),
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
                    child: const KesongMascot(
                      pose: KesongMascotPose.radio,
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
                      borderRadius: BorderRadius.circular(KesongRadius.pill),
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
                          fm.active
                              ? '正在为你挑选'
                              : directEntry
                              ? '为你连续挑选'
                              : '先选频道，再开播',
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
            directEntry ? fm.mode.label : '${fm.mode.label} FM',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            isPlayingFm && currentTitle != null
                ? '$currentTitle${currentArtist != null ? ' · $currentArtist' : ''}'
                : selectedOption != null
                ? selectedOption.name
                : fm.mode.hint,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
          ),
          const SizedBox(height: KesongSpace.lg),
          Row(
            children: <Widget>[
              Expanded(
                child: KesongPressable(
                  onTap: isBusy
                      ? null
                      : () async {
                          if (fm.active && player.queueOrigin == 'fm') {
                            await openKesongPlayer<void>(context, 'fm_page');
                          } else {
                            await controller.start();
                          }
                        },
                  scale: 0.97,
                  child: Container(
                    height: KesongTouch.comfortable,
                    decoration: BoxDecoration(
                      color: colors.accentInk,
                      borderRadius: BorderRadius.circular(KesongRadius.pill),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        if (isBusy)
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
                          fm.optionsLoading
                              ? '正在加载玩法…'
                              : fm.loading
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
                const SizedBox(width: KesongSpace.sm),
                KesongCoverArt(cover: currentCover, size: 46, radius: 12),
              ],
            ],
          ),
          const SizedBox(height: KesongSpace.sm),
          Text(
            directEntry && fm.hasOptions
                ? '点模式或风格场景直接开播 · 开播后自动连着播'
                : '选台和开播分开 · 开播后自动连着为你播',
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
    this.actionLabel,
    this.onAction,
  });

  final String text;
  final KesongColors colors;
  final ThemeData theme;
  final bool error;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: KesongSpace.sm,
        vertical: KesongSpace.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(KesongRadius.md),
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
          if (actionLabel != null && onAction != null) ...<Widget>[
            const SizedBox(width: 6),
            KesongPillChip(
              label: actionLabel!,
              selected: false,
              dense: true,
              onTap: onAction!,
            ),
          ],
        ],
      ),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks({
    required this.colors,
    required this.theme,
    this.kugouStyle = true,
    this.optionsStyle = false,
  });

  final KesongColors colors;
  final ThemeData theme;
  final bool kugouStyle;
  final bool optionsStyle;

  @override
  Widget build(BuildContext context) {
    final rows = <(IconData, String, String)>[
      (
        Icons.auto_awesome_rounded,
        '边放边领',
        kugouStyle
            ? '每切一首都会把上一首听了多久回传给推荐，快放完自动补下一批。'
            : '听完或切歌后会自动领下一批推荐，快放完自动补队列。',
      ),
      (Icons.filter_alt_outlined, '不重复', '最近 240 首会在本地记成去重窗口，同一首短期内不会再推。'),
      (
        Icons.swap_horiz_rounded,
        '随时换台',
        kugouStyle
            ? '频道选择和开播分开；点「换一批」才会丢掉当前 FM 队列重新领歌。'
            : optionsStyle
            ? '在页面上换听歌模式或风格场景，会按新选择重新开一批；点「换一批」按当前选择再领。'
            : '回发现页点另一张卡片就能换玩法；点「换一批」重新领一批。',
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('FM 是怎么工作的', style: theme.textTheme.titleSmall),
        const SizedBox(height: KesongSpace.xs),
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

class _LoadingOptions extends StatelessWidget {
  const _LoadingOptions({required this.colors, required this.theme});

  final KesongColors colors;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return KesongCard(
      padding: const EdgeInsets.all(KesongSpace.md),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: colors.accentInk,
            ),
          ),
          const SizedBox(width: KesongSpace.sm),
          Expanded(
            child: Text(
              '正在加载听歌模式和风格场景…',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}

const int _fmOptionPreviewLimit = 6;

List<PluginFmOption> _previewGroupOptions(
  PluginFmOptionGroup group,
  String selectedId,
) {
  final all = group.options;
  if (all.length <= _fmOptionPreviewLimit) return all;
  final selectedIndex = all.indexWhere((option) => option.id == selectedId);
  if (selectedIndex < 0 || selectedIndex < _fmOptionPreviewLimit) {
    return all.sublist(0, _fmOptionPreviewLimit);
  }
  // 选中的风格不在默认六项里时，用选中项替换最后一项，保证主页面能看到当前选择。
  return <PluginFmOption>[
    ...all.take(_fmOptionPreviewLimit - 1),
    all[selectedIndex],
  ];
}

class _GuessOptionsSection extends ConsumerWidget {
  const _GuessOptionsSection({required this.fm});

  final FmState fm;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final controller = ref.read(fmControllerProvider.notifier);
    final catalog = fm.options;

    Future<void> openAllOptions(PluginFmOptionGroup group) async {
      final picked = await showKesongSheet<String>(
        context: context,
        builder: (_) => _AllOptionsSheet(group: group, selectedId: fm.optionId),
      );
      if (picked == null || !context.mounted) return;
      await controller.selectOption(picked);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (catalog.subtitle.isNotEmpty) ...<Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.auto_awesome_rounded,
                size: 15,
                color: colors.accentInk,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  catalog.subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: KesongSpace.sm),
        ],
        for (var i = 0; i < catalog.groups.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: KesongSpace.sm),
          _OptionGroupCard(
            group: catalog.groups[i],
            selectedId: fm.optionId,
            onSelected: (id) => controller.selectOption(id),
            onOpenAll: () => openAllOptions(catalog.groups[i]),
          ),
        ],
        const SizedBox(height: KesongSpace.sm),
        Text(
          '点一下就会按这个选择开播；正在播时切换会重新领一批。',
          style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
        ),
      ],
    );
  }
}

class _OptionGroupCard extends StatelessWidget {
  const _OptionGroupCard({
    required this.group,
    required this.selectedId,
    required this.onSelected,
    required this.onOpenAll,
  });

  final PluginFmOptionGroup group;
  final String selectedId;
  final ValueChanged<String> onSelected;
  final VoidCallback onOpenAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isGrid = group.layout == 'grid';
    final preview = isGrid
        ? _previewGroupOptions(group, selectedId)
        : group.options;
    return KesongCard(
      padding: const EdgeInsets.all(KesongSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(group.title, style: theme.textTheme.titleSmall),
          const SizedBox(height: KesongSpace.sm),
          if (isGrid)
            _OptionGrid(
              options: preview,
              selectedId: selectedId,
              onSelected: onSelected,
            )
          else
            Wrap(
              spacing: KesongSpace.xs,
              runSpacing: KesongSpace.xs,
              children: <Widget>[
                for (final option in group.options)
                  _ModeOptionChip(
                    option: option,
                    selected: option.id == selectedId,
                    onTap: () => onSelected(option.id),
                  ),
              ],
            ),
          if (isGrid &&
              group.options.length > _fmOptionPreviewLimit) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            _MoreOptionsButton(
              label: '展开全部 ${group.options.length} 个${group.title}',
              onTap: onOpenAll,
            ),
          ],
        ],
      ),
    );
  }
}

class _MoreOptionsButton extends StatelessWidget {
  const _MoreOptionsButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: label,
      child: KesongPressable(
        onTap: onTap,
        scale: 0.97,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(
            horizontal: KesongSpace.sm,
            vertical: KesongSpace.xs,
          ),
          decoration: BoxDecoration(
            color: colors.surfaceAt(0.72),
            borderRadius: BorderRadius.circular(KesongRadius.pill),
            border: Border.all(
              color: colors.isJelly
                  ? Color.alphaBlend(colors.line, colors.glassLine)
                  : colors.lineSoft,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                Icons.expand_more_rounded,
                size: 18,
                color: colors.accentInk,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AllOptionsSheet extends StatelessWidget {
  const _AllOptionsSheet({required this.group, required this.selectedId});

  final PluginFmOptionGroup group;
  final String selectedId;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;
    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: BoxDecoration(
          color: colors.surfaceSolid,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(KesongRadius.xxl),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: colors.line,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KesongGutter.page,
                KesongSpace.md,
                KesongSpace.sm,
                KesongSpace.xs,
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(group.title, style: theme.textTheme.titleLarge),
                        const SizedBox(height: 2),
                        Text(
                          '共 ${group.options.length} 个，点一下直接开播',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: colors.inkSoft),
                  ),
                ],
              ),
            ),
            Flexible(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth >= 620 ? 3 : 2;
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(
                      KesongGutter.page,
                      KesongSpace.xs,
                      KesongGutter.page,
                      KesongSpace.lg,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      mainAxisExtent: 64,
                    ),
                    itemCount: group.options.length,
                    itemBuilder: (context, index) {
                      final option = group.options[index];
                      return _OptionSheetTile(
                        option: option,
                        selected: option.id == selectedId,
                        onTap: () => Navigator.of(context).pop(option.id),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionSheetTile extends StatelessWidget {
  const _OptionSheetTile({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final PluginFmOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final jelly = colors.isJelly;
    final fg = selected
        ? (jelly ? colors.onAccent : colors.accentInk)
        : colors.inkSoft;
    final bg = selected
        ? (jelly ? colors.accent : colors.accentSoft)
        : colors.surfaceAt(0.86);
    return KesongPressable(
      onTap: onTap,
      scale: 0.96,
      child: AnimatedContainer(
        duration: KesongMotion.normal,
        curve: KesongMotion.emphasized,
        padding: const EdgeInsets.symmetric(horizontal: KesongSpace.sm),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(KesongRadius.lg),
          border: Border.all(
            color: selected
                ? (jelly
                      ? colors.accent
                      : colors.accent.withValues(alpha: 0.38))
                : (jelly
                      ? Color.alphaBlend(colors.line, colors.glassLine)
                      : colors.lineSoft),
          ),
        ),
        child: Row(
          children: <Widget>[
            _OptionIcon(
              url: option.iconUrl,
              size: 22,
              color: fg,
              fallback: _fallbackOptionIcon(option.name),
            ),
            const SizedBox(width: KesongSpace.xs),
            Expanded(
              child: Text(
                option.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: fg,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            if (selected) ...<Widget>[
              const SizedBox(width: 4),
              Icon(Icons.check_circle_rounded, size: 17, color: fg),
            ],
          ],
        ),
      ),
    );
  }
}

class _ModeOptionChip extends StatelessWidget {
  const _ModeOptionChip({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final PluginFmOption option;
  final bool selected;
  final VoidCallback onTap;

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
    final fallback = _fallbackOptionIcon(option.name);
    return KesongPressable(
      onTap: onTap,
      scale: 0.96,
      child: AnimatedContainer(
        duration: KesongMotion.normal,
        curve: KesongMotion.emphasized,
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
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
            _OptionIcon(
              url: option.iconUrl,
              size: 18,
              color: fg,
              fallback: fallback,
            ),
            const SizedBox(width: 6),
            Text(
              option.name,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionGrid extends StatelessWidget {
  const _OptionGrid({
    required this.options,
    required this.selectedId,
    required this.onSelected,
  });

  final List<PluginFmOption> options;
  final String selectedId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 560 ? 4 : 3;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 86,
          ),
          itemCount: options.length,
          itemBuilder: (context, index) {
            final option = options[index];
            return _OptionTile(
              option: option,
              selected: option.id == selectedId,
              onTap: () => onSelected(option.id),
            );
          },
        );
      },
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final PluginFmOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final jelly = colors.isJelly;
    final fg = selected
        ? (jelly ? colors.onAccent : colors.accentInk)
        : colors.inkSoft;
    final bg = selected
        ? (jelly ? colors.accent : colors.accentSoft)
        : colors.surfaceAt(0.86);
    return KesongPressable(
      onTap: onTap,
      scale: 0.95,
      child: AnimatedContainer(
        duration: KesongMotion.normal,
        curve: KesongMotion.emphasized,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? (jelly
                      ? colors.accent
                      : colors.accent.withValues(alpha: 0.38))
                : (jelly
                      ? Color.alphaBlend(colors.line, colors.glassLine)
                      : colors.lineSoft),
          ),
          boxShadow: selected
              ? null
              : <BoxShadow>[
                  BoxShadow(
                    color: colors.shadowSoft.withValues(alpha: 0.35),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            _OptionIcon(
              url: option.iconUrl,
              size: 26,
              color: fg,
              fallback: _fallbackOptionIcon(option.name),
            ),
            const SizedBox(height: 7),
            Text(
              option.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.labelMedium?.copyWith(
                color: fg,
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionIcon extends StatelessWidget {
  const _OptionIcon({
    required this.url,
    required this.size,
    required this.color,
    required this.fallback,
  });

  final String url;
  final double size;
  final Color color;
  final IconData fallback;

  @override
  Widget build(BuildContext context) {
    final fallbackIcon = Icon(fallback, size: size, color: color);
    if (url.isEmpty) return fallbackIcon;
    return Image(
      image: kesongSizedImageProvider(
        KesongNetworkImageProvider(url, headers: kesongImageHeaders(url)),
        width: size,
        height: size,
      ),
      width: size,
      height: size,
      fit: BoxFit.contain,
      color: color,
      colorBlendMode: BlendMode.srcIn,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, syncLoaded) {
        if (syncLoaded || frame != null) return child;
        return fallbackIcon;
      },
      errorBuilder: (context, error, stackTrace) => fallbackIcon,
    );
  }
}

IconData _fallbackOptionIcon(String name) {
  final text = name.toLowerCase();
  if (text.contains('探索')) return Icons.explore_rounded;
  if (text.contains('默认')) return Icons.auto_awesome_rounded;
  if (text.contains('熟悉')) return Icons.favorite_rounded;
  if (text.contains('dj') || text.contains('电音')) {
    return Icons.headphones_rounded;
  }
  if (text.contains('热门')) return Icons.local_fire_department_rounded;
  if (text.contains('新歌')) return Icons.fiber_new_rounded;
  if (text.contains('助眠') || text.contains('睡眠')) {
    return Icons.bedtime_rounded;
  }
  if (text.contains('专注')) return Icons.center_focus_strong_rounded;
  if (text.contains('暴汗') || text.contains('运动')) {
    return Icons.fitness_center_rounded;
  }
  if (text.contains('粤语') ||
      text.contains('欧美') ||
      text.contains('韩语') ||
      text.contains('日语')) {
    return Icons.translate_rounded;
  }
  if (text.contains('古典')) return Icons.piano_rounded;
  if (text.contains('国风')) return Icons.auto_stories_rounded;
  if (text.contains('r&b') || text.contains('kpop')) {
    return Icons.mic_external_on_rounded;
  }
  if (text.contains('伤感') || text.contains('情感')) {
    return Icons.favorite_border_rounded;
  }
  if (text.contains('散步') || text.contains('旅行') || text.contains('驾车')) {
    return Icons.directions_walk_rounded;
  }
  if (text.contains('音乐视频')) return Icons.video_library_rounded;
  if (text.contains('喜剧') || text.contains('欢快')) {
    return Icons.sentiment_very_satisfied_rounded;
  }
  return Icons.music_note_rounded;
}
