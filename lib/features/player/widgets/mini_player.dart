import 'dart:ui' show ImageFilter;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/haptics.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../library/cache_controller.dart';
import '../player_controller.dart';
import 'cover_art.dart';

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
                                        context.push('/player');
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
