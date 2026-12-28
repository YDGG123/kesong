import 'dart:ui' show ImageFilter;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/haptics.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_responsive.dart';
import '../../library/cache_controller.dart';
import '../player_controller.dart';
import '../engine/playback_clock.dart';
import 'cover_art.dart';
import 'player_progress.dart';
import 'player_sheets.dart';
import '../../../core/diagnostics/kesong_navigation_log.dart';

/// 全局迷你播放条：浮在底部导航上方，点按进播放页，右侧可直接切歌与播放/暂停。
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(
      playerControllerProvider.select((state) => state.track),
    );
    final playing = ref.watch(
      playerControllerProvider.select((state) => state.isPlaying),
    );
    final loading = ref.watch(
      playerControllerProvider.select((state) => state.isLoading),
    );
    final duration = ref.watch(
      playerControllerProvider.select((state) => state.duration),
    );
    final localCover = ref.watch(
      cacheControllerProvider.select(
        (cache) => track == null ? null : cache.entries[track.id]?.coverPath,
      ),
    );
    final hasTrack = track != null;
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final clock = ref.watch(playbackClockProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    return IgnorePointer(
      ignoring: !hasTrack,
      child: AnimatedSlide(
        offset: hasTrack ? Offset.zero : const Offset(0, 0.28),
        duration: KesongMotion.slow,
        curve: KesongMotion.emphasized,
        child: AnimatedOpacity(
          opacity: hasTrack ? 1 : 0,
          duration: KesongMotion.normal,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: KesongSpace.md),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(KesongRadius.lg),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  height: 62,
                  decoration: BoxDecoration(
                    color: colors.glassStrong,
                    borderRadius: BorderRadius.circular(KesongRadius.lg),
                    border: Border.all(color: colors.line),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: colors.shadowCard,
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: track == null
                      ? const SizedBox.shrink()
                      : Stack(
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Semantics(
                                    button: true,
                                    label:
                                        '正在播放 ${track.title}，${track.artist}，点按打开播放页',
                                    child: KesongPressable(
                                      onTap: () {
                                        KesongHaptics.selection();
                                        openKesongPlayer<void>(
                                          context,
                                          'mini_player',
                                        );
                                      },
                                      haptic: false,
                                      scale: 0.985,
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          10,
                                          8,
                                          4,
                                          9,
                                        ),
                                        child: Row(
                                          children: <Widget>[
                                            KesongCoverArt(
                                              cover: track.cover,
                                              localPath: localCover,
                                              size: 42,
                                              radius: 12,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: <Widget>[
                                                  Text(
                                                    track.title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: theme
                                                        .textTheme
                                                        .titleSmall
                                                        ?.copyWith(
                                                          fontSize: 14,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    track.artist,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: theme
                                                        .textTheme
                                                        .bodySmall
                                                        ?.copyWith(
                                                          color: colors.muted,
                                                          fontSize: 11.5,
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    _MiniControl(
                                      icon: Icons.skip_previous_rounded,
                                      label: '上一首',
                                      onTap: () {
                                        KesongHaptics.tap();
                                        controller.previous();
                                      },
                                    ),
                                    Semantics(
                                      button: true,
                                      label: loading
                                          ? '正在缓冲'
                                          : (playing ? '暂停' : '播放'),
                                      child: KesongPressable(
                                        onTap: () {
                                          KesongHaptics.tap();
                                          controller.toggle();
                                        },
                                        haptic: false,
                                        scale: 0.9,
                                        child: SizedBox(
                                          width: KesongTouch.minTarget,
                                          height: KesongTouch.minTarget,
                                          child: Center(
                                            child: loading
                                                ? SizedBox(
                                                    width: 18,
                                                    height: 18,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 2.2,
                                                      valueColor:
                                                          AlwaysStoppedAnimation<
                                                            Color
                                                          >(colors.accentInk),
                                                    ),
                                                  )
                                                : Icon(
                                                    playing
                                                        ? Icons.pause_rounded
                                                        : Icons
                                                              .play_arrow_rounded,
                                                    size: 30,
                                                    color: colors.accentInk,
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    _MiniControl(
                                      icon: Icons.skip_next_rounded,
                                      label: '下一首',
                                      onTap: () {
                                        KesongHaptics.tap();
                                        controller.next();
                                      },
                                    ),
                                    const SizedBox(width: 2),
                                  ],
                                ),
                              ],
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: AnimatedBuilder(
                                animation: clock,
                                builder: (context, child) {
                                  final total = duration > 0
                                      ? duration
                                      : (track.duration ?? 0);
                                  final fraction = total > 0
                                      ? (clock.position / total)
                                            .clamp(0.0, 1.0)
                                            .toDouble()
                                      : 0.0;
                                  return Align(
                                    alignment: Alignment.centerLeft,
                                    child: FractionallySizedBox(
                                      widthFactor: fraction,
                                      child: Container(
                                        height: 2.5,
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            colors: colors.isJelly
                                                ? <Color>[
                                                    colors.accent,
                                                    colors.accent2,
                                                    Color.lerp(
                                                      colors.accent2,
                                                      colors.warmStart,
                                                      0.55,
                                                    )!,
                                                  ]
                                                : <Color>[
                                                    colors.accent,
                                                    colors.accentDeep,
                                                  ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 迷你播放条上的上一首/下一首按钮。
class _MiniControl extends StatelessWidget {
  const _MiniControl({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      label: label,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.88,
        child: SizedBox(
          width: KesongTouch.minTarget,
          height: KesongTouch.minTarget,
          child: Center(child: Icon(icon, size: 26, color: colors.ink)),
        ),
      ),
    );
  }
}

/// 手机横屏底部固定停靠 Dock 迷你播放条（画板 05B-01）：
/// 不再悬空居中遮挡正文，固定停靠在右侧内容列底部，左右对齐主内容边界。
class LandscapeDockMiniPlayer extends ConsumerWidget {
  const LandscapeDockMiniPlayer({super.key});

  Future<void> _openPlayer(BuildContext context, String source) async {
    await openKesongPlayer<void>(context, source);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final track = ref.watch(playerControllerProvider.select((s) => s.track));
    final playing = ref.watch(
      playerControllerProvider.select((s) => s.isPlaying),
    );
    final loading = ref.watch(
      playerControllerProvider.select((s) => s.isLoading || s.buffering),
    );
    final localCover = ref.watch(
      cacheControllerProvider.select(
        (cache) => track == null ? null : cache.entries[track.id]?.coverPath,
      ),
    );
    final clock = ref.read(playerControllerProvider.notifier).clock;
    final controller = ref.read(playerControllerProvider.notifier);
    final duration = ref.watch(
      playerControllerProvider.select((s) => s.duration),
    );
    if (track == null) return const SizedBox.shrink();

    return ClipRRect(
      key: const Key('shell-landscape-dock'),
      borderRadius: BorderRadius.circular(KesongRadius.xl),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          height: kKesongLandscapeDockHeight,
          padding: const EdgeInsets.symmetric(horizontal: KesongSpace.sm),
          decoration: BoxDecoration(
            color: colors.glassStrong,
            borderRadius: BorderRadius.circular(KesongRadius.xl),
            border: Border.all(color: colors.glassLine),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: colors.shadowCard,
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final showProgress = constraints.maxWidth >= 700;
              return Row(
                children: <Widget>[
                  Flexible(
                    flex: 5,
                    child: KesongPressable(
                      onTap: () => _openPlayer(context, 'dock_mini'),
                      haptic: false,
                      scale: 0.98,
                      semanticLabel: '打开播放页，${track.title}，${track.artist}',
                      child: SizedBox(
                        height: kKesongLandscapeDockHeight,
                        child: Row(
                          children: <Widget>[
                            KesongCoverArt(
                              cover: track.cover,
                              localPath: localCover,
                              size: 38,
                              radius: KesongRadius.sm,
                              iconSize: 20,
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      color: colors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: KesongSpace.xs),
                  _DockIconButton(
                    icon: Icons.skip_previous_rounded,
                    semanticLabel: '上一首',
                    onTap: () => controller.previous(),
                  ),
                  KesongPressable(
                    onTap: () => controller.toggle(),
                    semanticLabel: playing ? '暂停' : '播放',
                    scale: 0.92,
                    child: SizedBox(
                      width: KesongTouch.minTarget,
                      height: KesongTouch.minTarget,
                      child: Center(
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: colors.accent,
                            gradient: colors.isJelly
                                ? LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: <Color>[
                                      colors.accent,
                                      colors.accent2,
                                    ],
                                  )
                                : null,
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: colors.accentDeep.withValues(
                                  alpha: 0.28,
                                ),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: <Widget>[
                              if (colors.isJelly)
                                Positioned.fill(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.center,
                                        colors: <Color>[
                                          colors.glassShine.withValues(
                                            alpha: colors.glassShine.a * 0.85,
                                          ),
                                          colors.glassShine.withValues(
                                            alpha: 0,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              if (loading)
                                SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colors.onAccent,
                                  ),
                                )
                              else
                                Icon(
                                  playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 20,
                                  color: colors.onAccent,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  _DockIconButton(
                    icon: Icons.skip_next_rounded,
                    semanticLabel: '下一首',
                    onTap: () => controller.next(),
                  ),
                  if (showProgress) ...<Widget>[
                    const SizedBox(width: KesongSpace.xs),
                    SizedBox(
                      width: 130,
                      child: _DockProgressBar(
                        clock: clock,
                        duration: duration > 0
                            ? duration
                            : (track.duration ?? 0),
                        onSeek: (sec) => controller.seek(sec),
                      ),
                    ),
                  ],
                  _DockIconButton(
                    icon: Icons.queue_music_rounded,
                    semanticLabel: '播放队列',
                    onTap: () => showQueueSheet(context),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DockIconButton extends StatelessWidget {
  const _DockIconButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.92,
      semanticLabel: semanticLabel,
      child: SizedBox(
        width: KesongTouch.minTarget,
        height: KesongTouch.minTarget,
        child: Icon(icon, size: 20, color: colors.ink),
      ),
    );
  }
}

class _DockProgressBar extends StatelessWidget {
  const _DockProgressBar({
    required this.clock,
    required this.duration,
    required this.onSeek,
  });

  final PlaybackClock clock;
  final double duration;
  final ValueChanged<double> onSeek;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return AnimatedBuilder(
      animation: clock,
      builder: (context, _) {
        final pos = clock.position.clamp(0.0, duration > 0 ? duration : 1.0);
        final fraction = duration > 0 ? pos / duration : 0.0;
        return Semantics(
          slider: true,
          label: '播放进度',
          value: '${formatPlaybackTime(pos)} / ${formatPlaybackTime(duration)}',
          child: LayoutBuilder(
            builder: (context, c) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                if (duration <= 0) return;
                final f = (d.localPosition.dx / c.maxWidth).clamp(0.0, 1.0);
                onSeek(f * duration);
              },
              child: SizedBox(
                height: KesongTouch.minTarget,
                child: Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                    child: LinearProgressIndicator(
                      value: fraction.clamp(0.0, 1.0),
                      minHeight: 4,
                      backgroundColor: colors.line,
                      valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
