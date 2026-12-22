import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../player/dislike_controller.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/mini_player.dart';
import 'cloud_library_controller.dart';
import 'widgets/account_track_tile.dart';

/// 每日推荐：按天缓存，下拉刷新；点歌从该位置起播整组推荐。
class DailyPage extends ConsumerWidget {
  const DailyPage({super.key});

  Future<void> _play(
    BuildContext context,
    WidgetRef ref,
    List<Track> tracks,
    int index,
  ) async {
    if (index < 0 || index >= tracks.length) return;
    await ref
        .read(playerControllerProvider.notifier)
        .playTrack(tracks[index], queue: tracks, index: index);
    if (context.mounted) context.push('/player');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(cloudLibraryControllerProvider);
    final controller = ref.read(cloudLibraryControllerProvider.notifier);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((s) => s.hasTrack),
    );
    final dislike = ref.watch(dislikeControllerProvider);
    final allTracks = state.dailyTracks;
    // 「不喜欢」的歌在展示层隐藏：原始缓存保留，恢复推荐后立刻回来。
    final tracks = allTracks
        .where((track) => !dislike.isDisliked(track))
        .toList(growable: false);
    final hiddenCount = allTracks.length - tracks.length;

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
                  title: '每日推荐',
                  subtitle: state.dailyDate.isEmpty
                      ? '根据你的口味每天换一批'
                      : '${state.dailyDate} · ${tracks.length} 首',
                  trailing: KesongIconButton(
                    icon: Icons.refresh_rounded,
                    tooltip: '换一批并刷新',
                    onTap: state.dailyLoading
                        ? null
                        : () => controller.loadDaily(force: true),
                  ),
                ),
              ),
              Expanded(
                child: state.dailyLoading && allTracks.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : state.dailyError != null && allTracks.isEmpty
                    ? KesongStateView(
                        icon: Icons.cloud_off_rounded,
                        mascot: KesongMascotPose.sad,
                        title: '今天没拿到推荐',
                        message: state.dailyError,
                        actionLabel: '重试',
                        actionIcon: Icons.refresh_rounded,
                        onAction: () => controller.loadDaily(force: true),
                      )
                    : allTracks.isEmpty
                    ? KesongStateView(
                        icon: Icons.wb_sunny_outlined,
                        mascot: KesongMascotPose.sun,
                        title: '今天的推荐还没来',
                        message: '下拉刷新一下，或者先去听几首歌再回来。',
                        actionLabel: '刷新',
                        onAction: () => controller.loadDaily(force: true),
                      )
                    : tracks.isEmpty
                    ? KesongStateView(
                        icon: Icons.thumb_down_outlined,
                        mascot: KesongMascotPose.sad,
                        title: '今天的歌都被标了不喜欢',
                        message: '去「不喜欢的歌」里把想听的恢复推荐，它们会重新出现。',
                        actionLabel: '管理不喜欢的歌',
                        actionIcon: Icons.tune_rounded,
                        onAction: () => context.push('/dislikes'),
                      )
                    : RefreshIndicator(
                        onRefresh: () => controller.loadDaily(force: true),
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                            12,
                            KesongSpace.sm,
                            12,
                            hasPlayer ? 214 : 120,
                          ),
                          children: <Widget>[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                KesongSpace.xs,
                                0,
                                KesongSpace.xs,
                                KesongSpace.sm,
                              ),
                              child: KesongCard(
                                padding: const EdgeInsets.all(KesongSpace.md),
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: colors.isJelly
                                      ? <Color>[
                                          colors.warmStart,
                                          colors.sageStart,
                                          colors.coolStart,
                                        ]
                                      : <Color>[
                                          colors.warmStart,
                                          colors.warmEnd,
                                        ],
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            '今天为你挑了 ${tracks.length} 首',
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '每天零点后自动更新，离线时显示上次缓存',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: colors.inkSoft,
                                                ),
                                          ),
                                          const SizedBox(
                                            height: KesongSpace.sm,
                                          ),
                                          KesongPrimaryButton(
                                            label: '播放全部',
                                            icon: Icons.play_arrow_rounded,
                                            expand: false,
                                            onTap: () =>
                                                _play(context, ref, tracks, 0),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: KesongSpace.xs),
                                    const KesongMascot(
                                      pose: KesongMascotPose.sun,
                                      size: 78,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (state.dailyError != null)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: KesongSpace.sm,
                                ),
                                child: Text(
                                  '刷新失败，先显示上次缓存：${state.dailyError}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.danger,
                                  ),
                                ),
                              ),
                            if (hiddenCount > 0)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: KesongSpace.sm,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      Icons.thumb_down_outlined,
                                      size: 15,
                                      color: colors.muted,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        '已隐藏 $hiddenCount 首不喜欢的歌',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(color: colors.muted),
                                      ),
                                    ),
                                    KesongPressable(
                                      onTap: () => context.push('/dislikes'),
                                      haptic: false,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 4,
                                        ),
                                        child: Text(
                                          '管理',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: colors.accentInk,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            KesongCard(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Column(
                                children: <Widget>[
                                  for (var i = 0; i < tracks.length; i++)
                                    AccountTrackTile(
                                      track: tracks[i],
                                      index: i,
                                      onTap: () =>
                                          _play(context, ref, tracks, i),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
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
