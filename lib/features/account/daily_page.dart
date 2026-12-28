import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../player/dislike_controller.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/mini_player.dart';
import 'cloud_library_controller.dart';
import 'widgets/account_track_tile.dart';
import '../../core/diagnostics/kesong_navigation_log.dart';

/// 每日推荐：按天缓存，下拉刷新；点歌从该位置起播整组推荐。
class DailyPage extends ConsumerStatefulWidget {
  const DailyPage({super.key});

  @override
  ConsumerState<DailyPage> createState() => _DailyPageState();
}

class _DailyPageState extends ConsumerState<DailyPage> {
  @override
  void initState() {
    super.initState();
    // 进入页面时按天检查：当天还没拉到或已经跨天就自动补拉，不用手动点刷新。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(cloudLibraryControllerProvider.notifier).loadDaily());
    });
  }

  Future<void> _play(
    BuildContext context,
    List<Track> tracks,
    int index,
  ) async {
    if (index < 0 || index >= tracks.length) return;
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playTrack(
            tracks[index],
            queue: tracks,
            index: index,
            origin: 'daily',
          ),
    );
    if (context.mounted) {
      await openKesongPlayer<void>(context, 'daily_page');
    }
  }

  @override
  Widget build(BuildContext context) {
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

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        colors: colors,
        theme: theme,
        state: state,
        controller: controller,
        tracks: tracks,
        allTracks: allTracks,
        hiddenCount: hiddenCount,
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
                    ? const _DailySkeleton()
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
                          physics: const AlwaysScrollableScrollPhysics(),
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
                                                _play(context, tracks, 0),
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
                                      key: const ValueKey<String>(
                                        'daily-manage-dislikes',
                                      ),
                                      onTap: () => context.push('/dislikes'),
                                      haptic: false,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minWidth: KesongTouch.minTarget,
                                          minHeight: KesongTouch.minTarget,
                                        ),
                                        child: Center(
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
                                      onTap: () => _play(context, tracks, i),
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

  Widget _buildLandscape(
    BuildContext context, {
    required KesongColors colors,
    required ThemeData theme,
    required CloudLibraryState state,
    required CloudLibraryController controller,
    required List<Track> tracks,
    required List<Track> allTracks,
    required int hiddenCount,
  }) {
    final currentTrackId = ref.watch(
      playerControllerProvider.select((s) => s.track?.id),
    );
    final subtitle = state.dailyDate.isEmpty
        ? '根据你的口味每天换一批'
        : '${state.dailyDate} · ${tracks.length} 首';
    final countText = tracks.isEmpty ? allTracks.length : tracks.length;

    Widget right;
    if (state.dailyLoading && allTracks.isEmpty) {
      right = const _DailySkeleton();
    } else if (state.dailyError != null && allTracks.isEmpty) {
      right = KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: Icons.cloud_off_rounded,
          mascot: KesongMascotPose.sad,
          title: '今天没拿到推荐',
          message: state.dailyError,
          actionLabel: '重试',
          actionIcon: Icons.refresh_rounded,
          onAction: () => controller.loadDaily(force: true),
        ),
      );
    } else if (allTracks.isEmpty) {
      right = KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: Icons.wb_sunny_outlined,
          mascot: KesongMascotPose.sun,
          title: '今天的推荐还没来',
          message: '刷新一下，或者先去听几首歌再回来。',
          actionLabel: '刷新',
          actionIcon: Icons.refresh_rounded,
          onAction: () => controller.loadDaily(force: true),
        ),
      );
    } else if (tracks.isEmpty) {
      right = KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: Icons.thumb_down_outlined,
          mascot: KesongMascotPose.sad,
          title: '今天的歌都被标了不喜欢',
          message: '去「不喜欢的歌」里把想听的恢复推荐，它们会重新出现。',
          actionLabel: '管理不喜欢的歌',
          actionIcon: Icons.tune_rounded,
          onAction: () => context.push('/dislikes'),
        ),
      );
    } else {
      right = RefreshIndicator(
        onRefresh: () => controller.loadDaily(force: true),
        child: GridView.builder(
          key: const ValueKey<String>('daily-landscape-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 4),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: 50,
            crossAxisSpacing: 8,
          ),
          itemCount: tracks.length,
          itemBuilder: (context, index) {
            final track = tracks[index];
            return AccountLandscapeTrackTile(
              key: ValueKey<String>('daily-landscape-track-$index'),
              track: track,
              highlight: currentTrackId == track.id,
              onTap: () => _play(context, tracks, index),
            );
          },
        ),
      );
    }

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: KesongLandscapeSecondaryScaffold(
            title: '每日推荐',
            subtitle: subtitle,
            actions: <Widget>[
              KesongLandscapeIconAction(
                icon: Icons.refresh_rounded,
                tooltip: '换一批并刷新',
                onTap: state.dailyLoading
                    ? null
                    : () => controller.loadDaily(force: true),
              ),
            ],
            leftWidth: 222,
            left: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  KesongCard(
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
                          : <Color>[colors.warmStart, colors.warmEnd],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '今天为你挑了',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.inkSoft,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '$countText 首',
                                    style: theme.textTheme.headlineMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w800,
                                          height: 1.15,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            const KesongMascot(
                              pose: KesongMascotPose.sun,
                              size: 56,
                            ),
                          ],
                        ),
                        const SizedBox(height: KesongSpace.xs),
                        Text(
                          '每天零点后自动更新，离线时显示上次缓存',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.inkSoft,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: KesongSpace.sm),
                        KesongPrimaryButton(
                          key: const ValueKey<String>(
                            'daily-landscape-play-all',
                          ),
                          label: '播放全部',
                          icon: Icons.play_arrow_rounded,
                          onTap: tracks.isEmpty
                              ? null
                              : () => _play(context, tracks, 0),
                        ),
                      ],
                    ),
                  ),
                  if (state.dailyError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: KesongSpace.xs),
                      child: KesongCard(
                        padding: const EdgeInsets.all(KesongSpace.sm),
                        child: Text(
                          '刷新失败，先显示上次缓存：${state.dailyError}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.danger,
                          ),
                        ),
                      ),
                    ),
                  if (hiddenCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: KesongSpace.xs),
                      child: KesongCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: KesongSpace.sm,
                          vertical: 4,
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
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.inkSoft,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            KesongPressable(
                              key: const ValueKey<String>(
                                'daily-manage-dislikes',
                              ),
                              onTap: () => context.push('/dislikes'),
                              haptic: false,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: KesongTouch.minTarget,
                                  minHeight: KesongTouch.minTarget,
                                ),
                                child: Center(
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
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (hiddenCount == 0 && state.dailyError == null)
                    Padding(
                      padding: const EdgeInsets.only(top: KesongSpace.xs),
                      child: KesongCard(
                        padding: const EdgeInsets.all(KesongSpace.sm),
                        child: Text(
                          '点「不喜欢」会少推同类并自动补位；默认按当前账号每天零点后换一批。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            child: right,
          ),
        ),
      ),
    );
  }
}

/// 每日推荐首次加载时的骨架屏：顶部推荐概览卡 + 歌曲列表占位。
class _DailySkeleton extends StatelessWidget {
  const _DailySkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const ValueKey<String>('daily-loading-skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        12,
        KesongSpace.sm,
        12,
        KesongSpace.xxl,
      ),
      children: <Widget>[
        KesongCard(
          padding: const EdgeInsets.all(KesongSpace.md),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const <Widget>[
                    KesongSkeleton(width: 150, height: 18),
                    SizedBox(height: 8),
                    KesongSkeleton(width: 186, height: 12),
                    SizedBox(height: 14),
                    KesongSkeleton(
                      width: 96,
                      height: KesongTouch.minTarget,
                      radius: KesongRadius.pill,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: KesongSpace.xs),
              const KesongSkeleton(
                width: 78,
                height: 78,
                shape: BoxShape.circle,
              ),
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        KesongCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: <Widget>[
              for (var i = 0; i < 6; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KesongSpace.sm,
                    vertical: 7,
                  ),
                  child: Row(
                    children: <Widget>[
                      const KesongSkeleton(width: 46, height: 46, radius: 12),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: const <Widget>[
                            KesongSkeleton(width: 140, height: 14),
                            SizedBox(height: 6),
                            KesongSkeleton(width: 92, height: 11),
                          ],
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
