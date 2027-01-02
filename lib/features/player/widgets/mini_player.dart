import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/state/app_settings.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/haptics.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_responsive.dart';
import '../../account/widgets/account_track_tile.dart'
    show kesongLocalCoverPathOf;
import '../../library/cache_controller.dart';
import '../player_controller.dart';
import '../engine/playback_clock.dart';
import '../models/track.dart';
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
    final buffering = ref.watch(
      playerControllerProvider.select((state) => state.buffering),
    );
    final duration = ref.watch(
      playerControllerProvider.select((state) => state.duration),
    );
    final collapsed = ref.watch(
      appSettingsProvider.select((settings) => settings.miniPlayerCollapsed),
    );
    final reduceMotion = ref.watch(
      appSettingsProvider.select((settings) => settings.reduceMotion),
    );
    final cachedLocalCover = ref.watch(
      cacheControllerProvider.select(
        (cache) => track == null ? null : cache.entries[track.id]?.coverPath,
      ),
    );
    final localTrackCover = track == null
        ? null
        : kesongLocalCoverPathOf(track);
    final localCover = localTrackCover ?? cachedLocalCover;
    final hasTrack = track != null;
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final clock = ref.watch(playbackClockProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    final Widget expandedBar = IgnorePointer(
      key: const ValueKey<String>('mini-player-expanded'),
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
                                    _MiniCollapseButton(
                                      onTap: () {
                                        KesongHaptics.selection();
                                        ref
                                            .read(appSettingsProvider.notifier)
                                            .setMiniPlayerCollapsed(true);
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

    final Widget collapsedDisc = track == null
        ? const SizedBox.shrink(
            key: ValueKey<String>('mini-player-collapsed-empty'),
          )
        : Padding(
            key: const ValueKey<String>('mini-player-collapsed'),
            padding: const EdgeInsets.only(right: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              mainAxisSize: MainAxisSize.max,
              children: <Widget>[
                _CollapsedMiniDisc(
                  key: const Key('mini-player-disc'),
                  track: track,
                  localCover: localCover,
                  playing: playing,
                  buffering: loading || buffering,
                  reduceMotion: reduceMotion,
                  duration: duration,
                  clock: clock,
                  size: 64,
                  onExpand: () {
                    ref
                        .read(appSettingsProvider.notifier)
                        .setMiniPlayerCollapsed(false);
                  },
                ),
              ],
            ),
          );

    return AnimatedSwitcher(
      duration: reduceMotion ? Duration.zero : KesongMotion.normal,
      switchInCurve: KesongMotion.emphasized,
      switchOutCurve: KesongMotion.exit,
      child: collapsed ? collapsedDisc : expandedBar,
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
    final cachedLocalCover = ref.watch(
      cacheControllerProvider.select(
        (cache) => track == null ? null : cache.entries[track.id]?.coverPath,
      ),
    );
    final localTrackCover = track == null
        ? null
        : kesongLocalCoverPathOf(track);
    final localCover = localTrackCover ?? cachedLocalCover;
    final clock = ref.read(playerControllerProvider.notifier).clock;
    final controller = ref.read(playerControllerProvider.notifier);
    final duration = ref.watch(
      playerControllerProvider.select((s) => s.duration),
    );
    final collapsed = ref.watch(
      appSettingsProvider.select((settings) => settings.miniPlayerCollapsed),
    );
    final reduceMotion = ref.watch(
      appSettingsProvider.select((settings) => settings.reduceMotion),
    );
    if (track == null) return const SizedBox.shrink();
    if (collapsed) {
      return Row(
        key: const Key('shell-landscape-collapsed'),
        mainAxisAlignment: MainAxisAlignment.end,
        mainAxisSize: MainAxisSize.max,
        children: <Widget>[
          _CollapsedMiniDisc(
            key: const Key('landscape-mini-disc'),
            track: track,
            localCover: localCover,
            playing: playing,
            buffering: loading,
            reduceMotion: reduceMotion,
            duration: duration,
            clock: clock,
            size: 66,
            onExpand: () {
              ref
                  .read(appSettingsProvider.notifier)
                  .setMiniPlayerCollapsed(false);
            },
          ),
        ],
      );
    }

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
                  _DockCollapseButton(
                    onTap: () {
                      KesongHaptics.selection();
                      ref
                          .read(appSettingsProvider.notifier)
                          .setMiniPlayerCollapsed(true);
                    },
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

/// 迷你播放条末尾的收起按钮：24pt 圆形视觉，40pt 点击热区。
class _MiniCollapseButton extends StatelessWidget {
  const _MiniCollapseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      label: '收起迷你播放条',
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.88,
        child: SizedBox(
          width: 40,
          height: KesongTouch.minTarget,
          child: Center(
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.ink.withValues(alpha: 0.06),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: colors.inkSoft,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 横屏 Dock 末尾的收起按钮：30pt 圆形视觉，44pt 点击热区。
class _DockCollapseButton extends StatelessWidget {
  const _DockCollapseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.9,
      semanticLabel: '收起迷你播放条',
      child: SizedBox(
        width: KesongTouch.minTarget,
        height: KesongTouch.minTarget,
        child: Center(
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.surfaceSoft,
              border: Border.all(color: colors.lineSoft),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: colors.inkSoft,
            ),
          ),
        ),
      ),
    );
  }
}

/// 收起态的悬浮唱片：播放时 9 秒/圈缓慢旋转，暂停/缓冲停在当前角度；
class _CollapsedMiniDisc extends StatefulWidget {
  const _CollapsedMiniDisc({
    super.key,
    required this.track,
    required this.localCover,
    required this.playing,
    required this.buffering,
    required this.reduceMotion,
    required this.duration,
    required this.clock,
    required this.size,
    required this.onExpand,
  });

  final Track track;
  final String? localCover;
  final bool playing;
  final bool buffering;
  final bool reduceMotion;
  final double duration;
  final PlaybackClock clock;
  final double size;
  final VoidCallback onExpand;

  @override
  State<_CollapsedMiniDisc> createState() => _CollapsedMiniDiscState();
}

class _CollapsedMiniDiscState extends State<_CollapsedMiniDisc>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;

  bool get _shouldSpin =>
      widget.playing && !widget.buffering && !widget.reduceMotion;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    );
    _syncSpin();
  }

  @override
  void didUpdateWidget(covariant _CollapsedMiniDisc oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSpin();
  }

  void _syncSpin() {
    if (!mounted) return;
    if (_shouldSpin) {
      if (!_spin.isAnimating) _spin.repeat();
    } else if (_spin.isAnimating) {
      _spin.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final size = widget.size;
    final vinylSize = size * 52 / 64;
    final labelSize = size * 31 / 64;
    final ringOpacity = widget.buffering ? 0.28 : (widget.playing ? 1.0 : 0.38);

    final Widget label = Stack(
      alignment: Alignment.center,
      children: <Widget>[
        SizedBox(
          width: labelSize,
          height: labelSize,
          child: ClipOval(
            child: AnimatedSwitcher(
              duration: widget.reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              switchInCurve: KesongMotion.standard,
              switchOutCurve: KesongMotion.standard,
              child: SizedBox(
                key: ValueKey<String>(
                  '${widget.track.id}|${widget.localCover ?? ''}|${widget.track.cover ?? ''}',
                ),
                width: labelSize,
                height: labelSize,
                child: KesongCoverArt(
                  cover: widget.track.cover,
                  localPath: widget.localCover,
                  size: labelSize,
                  radius: 999,
                  iconSize: labelSize * 0.42,
                  borderColor: Colors.transparent,
                ),
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.42),
                width: 1,
              ),
            ),
            child: SizedBox(width: labelSize, height: labelSize),
          ),
        ),
        IgnorePointer(
          child: Container(
            width: labelSize * 0.14,
            height: labelSize * 0.14,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF201915).withValues(alpha: 0.86),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.35),
                width: 0.7,
              ),
            ),
          ),
        ),
      ],
    );

    final Widget surface = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.glassStrong,
        border: Border.all(color: colors.line),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowCard,
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Center(
        child: SizedBox(
          width: vinylSize,
          height: vinylSize,
          child: RotationTransition(
            turns: _spin,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                CustomPaint(
                  size: Size.square(vinylSize),
                  painter: _VinylPainter(colors: colors),
                ),
                label,
              ],
            ),
          ),
        ),
      ),
    );

    return KesongPressable(
      onTap: () {
        KesongHaptics.selection();
        widget.onExpand();
      },
      haptic: false,
      scale: 0.93,
      semanticLabel: '展开迷你播放条，当前歌曲 ${widget.track.title}',
      child: SizedBox(
        width: size,
        height: size,
        child: AnimatedBuilder(
          animation: widget.clock,
          child: surface,
          builder: (context, child) {
            final total = widget.duration > 0
                ? widget.duration
                : (widget.track.duration ?? 0);
            final fraction = total > 0
                ? (widget.clock.position / total).clamp(0.0, 1.0).toDouble()
                : 0.0;
            return Stack(
              alignment: Alignment.center,
              children: <Widget>[
                ?child,
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ProgressRingPainter(
                        fraction: fraction,
                        color: colors.accent.withValues(alpha: ringOpacity),
                        trackColor: colors.line.withValues(
                          alpha: 0.55 * ringOpacity,
                        ),
                        stroke: 2.6,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _VinylPainter extends CustomPainter {
  const _VinylPainter({required this.colors});

  final KesongColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final base = Paint()
      ..shader = const RadialGradient(
        center: Alignment(-0.35, -0.45),
        radius: 1.15,
        colors: <Color>[
          Color(0xFF51443B),
          Color(0xFF2F2722),
          Color(0xFF191412),
        ],
        stops: <double>[0.0, 0.55, 1.0],
      ).createShader(rect);
    canvas.drawCircle(center, radius, base);

    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = Colors.white.withValues(alpha: 0.07);
    var grooveRadius = radius - 3.2;
    while (grooveRadius > radius * 0.60) {
      canvas.drawCircle(center, grooveRadius, groove);
      grooveRadius -= 3.2;
    }

    final sheen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.38
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: <Color>[
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: 0.16),
          Colors.white.withValues(alpha: 0),
        ],
        stops: const <double>[0.06, 0.19, 0.36],
      ).createShader(rect);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.72),
      -0.45,
      1.25,
      false,
      sheen,
    );

    canvas.drawCircle(
      center,
      radius - 0.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.10),
    );
  }

  @override
  bool shouldRepaint(covariant _VinylPainter oldDelegate) =>
      oldDelegate.colors != colors;
}

class _ProgressRingPainter extends CustomPainter {
  const _ProgressRingPainter({
    required this.fraction,
    required this.color,
    required this.trackColor,
    required this.stroke,
  });

  final double fraction;
  final Color color;
  final Color trackColor;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2 - stroke / 2 - 1.2;
    if (radius <= 0) return;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = trackColor,
    );
    final safeFraction = fraction.clamp(0.0, 1.0).toDouble();
    if (safeFraction <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * safeFraction,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _ProgressRingPainter oldDelegate) {
    return oldDelegate.fraction != fraction ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.stroke != stroke;
  }
}
