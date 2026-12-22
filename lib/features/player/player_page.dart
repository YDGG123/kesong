import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/haptics.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/active_account.dart';
import '../account/cloud_library_controller.dart';
import '../library/cache_controller.dart';
import '../library/models/cache_models.dart';
import '../library/widgets/library_sheets.dart';
import 'engine/playback_clock.dart';
import 'dislike_actions.dart';
import 'dislike_controller.dart';
import 'models/lyric.dart';
import 'models/track.dart';
import 'models/quality_preference.dart';
import 'player_controller.dart';
import 'widgets/cover_art.dart';
import 'widgets/cover_palette.dart';
import 'widgets/lyric_poster_sheet.dart';
import 'widgets/lyric_stage.dart';
import 'widgets/player_progress.dart';
import 'widgets/player_sheets.dart';

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key});

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Timer? _kickTimer;
  bool _showLyrics = false;
  CoverPalette? _palette;
  String _paletteKey = '';
  int _paletteToken = 0;
  double _dragDx = 0;
  double _dragDy = 0;
  bool _edgeDrag = false;
  double _edgeDx = 0;

  static const double _kEdgeBackWidth = 20;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      if (!mounted) return;
      ref.read(playbackClockProvider).notifyFrame();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncTicker(ref.read(playerControllerProvider).isPlaying);
    });
  }

  @override
  void dispose() {
    _kickTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  void _syncTicker(bool playing) {
    if (!mounted) return;
    if (playing) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive && _kickTimer == null) {
      _ticker.stop();
    }
  }

  /// 暂停时做一次短促的帧动画（歌词滚动 settle / 拖动进度条后刷新）。
  void _kickFrames() {
    if (!mounted) return;
    if (!_ticker.isActive) _ticker.start();
    _kickTimer?.cancel();
    _kickTimer = Timer(const Duration(milliseconds: 950), () {
      _kickTimer = null;
      if (!mounted) return;
      if (!ref.read(playerControllerProvider).isPlaying) {
        _ticker.stop();
      }
    });
  }

  void _toggleLyrics() {
    KesongHaptics.selection();
    setState(() => _showLyrics = !_showLyrics);
  }

  void _closePlayer() {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/search');
    }
  }

  /// 播放页/歌词页左右滑动切换上一首、下一首（与主流音乐 App 一致）。
  void _handleHorizontalSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final swipeNext = velocity < -360 || _dragDx < -88;
    final swipePrev = velocity > 360 || _dragDx > 88;
    _resetDrag();
    if (!swipeNext && !swipePrev) return;
    final controller = ref.read(playerControllerProvider.notifier);
    KesongHaptics.tap();
    if (swipeNext) {
      controller.next();
    } else {
      controller.previous();
    }
    _kickFrames();
  }

  /// 封面页上滑展开歌词、下滑收起播放页；歌词页的上下拖拽留给歌词预览。
  void _handleVerticalSwipe(DragEndDetails details) {
    if (_showLyrics) return;
    final velocity = details.primaryVelocity ?? 0;
    final openLyrics = velocity < -360 || _dragDy < -56;
    final closePlayer = velocity > 360 || _dragDy > 48;
    _resetDrag();
    if (openLyrics) {
      _toggleLyrics();
    } else if (closePlayer) {
      KesongHaptics.selection();
      _closePlayer();
    }
  }

  void _resetDrag() {
    if (_dragDx == 0 && _dragDy == 0 && _edgeDx == 0 && !_edgeDrag) return;
    setState(() {
      _dragDx = 0;
      _dragDy = 0;
      _edgeDx = 0;
      _edgeDrag = false;
    });
  }

  /// 左缘返回手势区宽度：与系统一致取左侧安全区与 20dp 的较大值。
  double _edgeZone(BuildContext context) {
    final padding = MediaQuery.paddingOf(context).left;
    return padding > _kEdgeBackWidth ? padding : _kEdgeBackWidth;
  }

  /// iOS 封面页的左缘留给系统原生返回手势；歌词页或其它平台由下面的拖拽处理。
  double _ignoredLeftZone(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.iOS &&
        !_showLyrics &&
        Navigator.of(context).canPop()) {
      return _edgeZone(context);
    }
    return 0;
  }

  void _handleHorizontalDragStart(Offset downPosition, BuildContext context) {
    final isEdge = downPosition.dx <= _edgeZone(context);
    _dragDx = 0;
    _dragDy = 0;
    _edgeDx = 0;
    _edgeDrag = isEdge;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    setState(() {
      if (_edgeDrag) {
        _edgeDx = (_edgeDx + details.delta.dx).clamp(0.0, 240.0);
      } else {
        _dragDx = (_dragDx + details.delta.dx).clamp(-220.0, 220.0);
      }
    });
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (_edgeDrag) {
      final velocity = details.primaryVelocity ?? 0;
      final dx = _edgeDx;
      _edgeDrag = false;
      _edgeDx = 0;
      setState(() {});
      if (dx < 56 && velocity <= 320) return;
      KesongHaptics.selection();
      if (_showLyrics) {
        setState(() => _showLyrics = false);
        _kickFrames();
      } else {
        _closePlayer();
      }
      return;
    }
    _handleHorizontalSwipe(details);
  }

  void _resolvePalette(String key, {String? cover, String? localPath}) {
    if (key == _paletteKey) return;
    _paletteKey = key;
    final token = ++_paletteToken;
    _palette = null;
    if (key == '|') return;
    CoverPaletteLoader.load(cover: cover, localPath: localPath).then((palette) {
      if (!mounted || token != _paletteToken) return;
      if (palette != null && palette != _palette) {
        setState(() => _palette = palette);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final clock = ref.watch(playbackClockProvider);
    final colors = KesongColors.of(context);
    final reduceMotion = ref.watch(
      appSettingsProvider.select((settings) => settings.reduceMotion),
    );
    final lyricFontScale = ref.watch(
      appSettingsProvider.select((settings) => settings.lyricTextSize.scale),
    );

    ref.listen<bool>(
      playerControllerProvider.select((value) => value.isPlaying),
      (previous, next) => _syncTicker(next),
    );
    ref.listen<double>(
      playerControllerProvider.select((value) => value.lyricOffset),
      (previous, next) => _kickFrames(),
    );

    if (state.track == null) {
      return Scaffold(
        backgroundColor: colors.bg,
        body: SafeArea(
          child: Column(
            children: <Widget>[
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.all(KesongSpace.xs),
                  child: KesongIconButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    iconSize: 17,
                    tooltip: '返回',
                    onTap: _closePlayer,
                  ),
                ),
              ),
              const Expanded(
                child: KesongStateView(
                  icon: Icons.music_note_rounded,
                  mascot: KesongMascotPose.sleep,
                  title: '还没有正在播放的歌',
                  message: '去搜索页找一首喜欢的歌，点一下就能开始播放。',
                ),
              ),
            ],
          ),
        ),
      );
    }

    final track = state.track!;
    final container = ProviderScope.containerOf(context, listen: false);
    final isFavorite = ref.watch(
      cloudLibraryControllerProvider.select(
        (value) => value.isLikedTrack(track),
      ),
    );
    final isDisliked = ref.watch(
      dislikeControllerProvider.select((value) => value.isDisliked(track)),
    );
    final cacheEntry = ref.watch(
      cacheControllerProvider.select((value) => value.entries[track.id]),
    );
    final cacheProgress = ref.watch(
      cacheControllerProvider.select((value) => value.progress[track.id]),
    );
    _resolvePalette(
      '${cacheEntry?.coverPath ?? ''}|${track.cover ?? ''}',
      cover: track.cover,
      localPath: cacheEntry?.coverPath,
    );
    return PopScope(
      canPop: !_showLyrics,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !_showLyrics) return;
        KesongHaptics.selection();
        _resetDrag();
        setState(() => _showLyrics = false);
        _kickFrames();
      },
      child: Scaffold(
        backgroundColor: colors.bg,
        body: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            _PlayerBackdrop(
              colors: colors,
              palette: _palette,
              playing: state.isPlaying,
              reduceMotion: reduceMotion,
            ),
            SafeArea(
              child: Column(
                children: <Widget>[
                  _TopBar(
                    track: track,
                    activeSource: state.playbackSource,
                    resolverName: state.resolverName,
                    qualityBitrate: state.playbackBitrate,
                    qualityPreference: state.playbackPreference,
                    buffering: state.buffering,
                    status: state.status,
                    trailing: _showLyrics
                        ? (state.lyricStatus == LyricLoadStatus.ready &&
                                  !state.lyric.isEmpty
                              ? KesongIconButton(
                                  icon: Icons.auto_awesome_rounded,
                                  tooltip: '歌词海报',
                                  onTap: () => showLyricPosterSheet(
                                    context,
                                    track: track,
                                    lyric: state.lyric,
                                    initialIndex: state.lyric.activeIndexAt(
                                      clock.position,
                                      offset: state.lyricOffset,
                                    ),
                                    palette: _palette,
                                    localCoverPath: cacheEntry?.coverPath,
                                  ),
                                )
                              : const SizedBox(width: KesongTouch.minTarget))
                        : KesongIconButton(
                            icon: Icons.lyrics_rounded,
                            tooltip: '显示歌词',
                            onTap: _toggleLyrics,
                          ),
                    onClose: _closePlayer,
                  ),
                  Expanded(
                    child: SizedBox(
                      width: double.infinity,
                      child: RawGestureDetector(
                        behavior: HitTestBehavior.translucent,
                        excludeFromSemantics: true,
                        gestures: <Type, GestureRecognizerFactory>{
                          _EdgeAwareHorizontalDragGestureRecognizer:
                              GestureRecognizerFactoryWithHandlers<
                                _EdgeAwareHorizontalDragGestureRecognizer
                              >(
                                () => _EdgeAwareHorizontalDragGestureRecognizer(
                                  debugOwner: this,
                                ),
                                (recognizer) {
                                  recognizer.ignoredLeftZone = () =>
                                      _ignoredLeftZone(context);
                                  recognizer.onStart = (_) =>
                                      _handleHorizontalDragStart(
                                        recognizer.downPosition,
                                        context,
                                      );
                                  recognizer.onUpdate =
                                      _handleHorizontalDragUpdate;
                                  recognizer.onCancel = _resetDrag;
                                  recognizer.onEnd = _handleHorizontalDragEnd;
                                },
                              ),
                          if (!_showLyrics)
                            VerticalDragGestureRecognizer:
                                GestureRecognizerFactoryWithHandlers<
                                  VerticalDragGestureRecognizer
                                >(
                                  () => VerticalDragGestureRecognizer(
                                    debugOwner: this,
                                  ),
                                  (recognizer) {
                                    recognizer.onStart = (_) => _resetDrag();
                                    recognizer.onUpdate = (details) {
                                      setState(() {
                                        _dragDy = (_dragDy + details.delta.dy)
                                            .clamp(-160.0, 160.0);
                                      });
                                    };
                                    recognizer.onCancel = _resetDrag;
                                    recognizer.onEnd = _handleVerticalSwipe;
                                  },
                                ),
                        },
                        child: Transform.translate(
                          offset: Offset(
                            _dragDx * 0.18 + _edgeDx * 0.32,
                            _showLyrics ? 0 : _dragDy * 0.08,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: KesongGutter.page,
                            ),
                            child: AnimatedSwitcher(
                              duration: reduceMotion
                                  ? KesongMotion.instant
                                  : KesongMotion.slow,
                              switchInCurve: KesongMotion.emphasized,
                              switchOutCurve: KesongMotion.exit,
                              transitionBuilder: (child, animation) {
                                final isLyrics =
                                    child.key ==
                                    const ValueKey<String>('lyrics');
                                final slide = Tween<Offset>(
                                  begin: Offset(0, isLyrics ? 0.05 : -0.02),
                                  end: Offset.zero,
                                ).animate(animation);
                                return FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: slide,
                                    child: child,
                                  ),
                                );
                              },
                              child: state.status == PlaybackStatus.error
                                  ? _ErrorPanel(
                                      key: const ValueKey<String>('error'),
                                      message: state.errorMessage ?? '播放出错了',
                                      detail: state.resolveNote,
                                      onRetry: controller.retry,
                                      onBack: _closePlayer,
                                    )
                                  : _showLyrics
                                  ? _LyricsPanel(
                                      key: const ValueKey<String>('lyrics'),
                                      state: state,
                                      clock: clock,
                                      reduceMotion: reduceMotion,
                                      lyricFontScale: lyricFontScale,
                                      onShowCover: _toggleLyrics,
                                      onCalibrate: () =>
                                          showLyricOffsetSheet(context),
                                      onSeek: (seconds) {
                                        controller.seek(seconds);
                                        _kickFrames();
                                      },
                                      onRetryLyric: controller.retryLyric,
                                    )
                                  : _PlayerPanel(
                                      key: const ValueKey<String>('player'),
                                      track: track,
                                      playing: state.isPlaying,
                                      loading: state.isLoading,
                                      buffering: state.buffering,
                                      isFavorite: isFavorite,
                                      isDisliked: isDisliked,
                                      cacheEntry: cacheEntry,
                                      cacheProgress: cacheProgress,
                                      tint: _palette?.primary,
                                      reduceMotion: reduceMotion,
                                      clock: clock,
                                      lyric:
                                          state.lyricStatus ==
                                              LyricLoadStatus.ready
                                          ? state.lyric
                                          : const LyricDocument.empty(),
                                      lyricOffset: state.lyricOffset,
                                      onToggleLyrics: _toggleLyrics,
                                      onToggleFavorite: () async {
                                        var loggedIn = ref
                                            .read(activeAccountProvider)
                                            .state
                                            .isLoggedIn;
                                        if (!loggedIn) {
                                          loggedIn = await showActiveLoginSheet(
                                            context,
                                          );
                                          if (!loggedIn || !context.mounted) {
                                            return;
                                          }
                                        }
                                        try {
                                          final nowLiked = await ref
                                              .read(
                                                cloudLibraryControllerProvider
                                                    .notifier,
                                              )
                                              .toggleLike(track);
                                          if (nowLiked) {
                                            await clearDislikeAfterLike(
                                              container,
                                              track,
                                            );
                                          }
                                          if (!context.mounted) return;
                                          ScaffoldMessenger.maybeOf(context)
                                            ?..hideCurrentSnackBar()
                                            ..showSnackBar(
                                              SnackBar(
                                                duration: const Duration(
                                                  milliseconds: 1400,
                                                ),
                                                content: Text(
                                                  nowLiked
                                                      ? '已加入「我喜欢」'
                                                      : '已取消喜欢',
                                                ),
                                              ),
                                            );
                                        } catch (error) {
                                          if (!context.mounted) return;
                                          ScaffoldMessenger.maybeOf(context)
                                            ?..hideCurrentSnackBar()
                                            ..showSnackBar(
                                              SnackBar(
                                                duration: const Duration(
                                                  milliseconds: 1800,
                                                ),
                                                content: Text('$error'),
                                              ),
                                            );
                                        }
                                      },
                                      onAddToPlaylist: () =>
                                          showAddToPlaylistSheet(
                                            context,
                                            track,
                                          ),
                                      onToggleDislike: () =>
                                          toggleDislikeFromUi(
                                            container: container,
                                            track: track,
                                            messenger:
                                                ScaffoldMessenger.maybeOf(
                                                  context,
                                                ),
                                          ),
                                      onOpenCache: () => context.push('/cache'),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      KesongSpace.xl,
                      KesongSpace.xs,
                      KesongSpace.xl,
                      0,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        PlayerProgress(
                          clock: clock,
                          duration: state.duration > 0
                              ? state.duration
                              : (state.track?.duration ?? 0),
                          onSeek: (seconds) {
                            controller.seek(seconds);
                            _kickFrames();
                          },
                        ),
                        const SizedBox(height: 2),
                        _ControlsRow(
                          playing: state.isPlaying,
                          loading: state.isLoading,
                          buffering: state.buffering,
                          reduceMotion: reduceMotion,
                          onPrevious: () {
                            KesongHaptics.tap();
                            controller.previous();
                            _kickFrames();
                          },
                          onToggle: () {
                            KesongHaptics.tap();
                            controller.toggle();
                          },
                          onNext: () {
                            KesongHaptics.tap();
                            controller.next();
                          },
                        ),
                        const SizedBox(height: 8),
                        _UtilitiesRow(
                          state: state,
                          onCycleMode: () {
                            KesongHaptics.selection();
                            controller.cyclePlayMode();
                          },
                          onQueue: () => showQueueSheet(context),
                          onSleep: () => showSleepSheet(context),
                          onSpeed: () => showSpeedSheet(context),
                        ),
                        const SizedBox(height: KesongSpace.xs),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AmbientTint {
  const _AmbientTint({required this.primary, required this.secondary});

  final Color primary;
  final Color secondary;

  static _AmbientTint lerp(_AmbientTint a, _AmbientTint b, double t) {
    return _AmbientTint(
      primary: Color.lerp(a.primary, b.primary, t)!,
      secondary: Color.lerp(a.secondary, b.secondary, t)!,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is _AmbientTint &&
        other.primary == primary &&
        other.secondary == secondary;
  }

  @override
  int get hashCode => Object.hash(primary, secondary);
}

class _AmbientTintTween extends Tween<_AmbientTint> {
  _AmbientTintTween({required _AmbientTint end}) : super(end: end);

  @override
  _AmbientTint lerp(double t) => _AmbientTint.lerp(begin!, end!, t);
}

/// 播放页氛围背景：从封面提取主色，渐变切换为主色光晕；没有封面时回退品牌色。
class _PlayerBackdrop extends StatelessWidget {
  const _PlayerBackdrop({
    required this.colors,
    required this.palette,
    required this.playing,
    required this.reduceMotion,
  });

  final KesongColors colors;
  final CoverPalette? palette;
  final bool playing;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final dark = colors.bg.computeLuminance() < 0.25;
    final target = _AmbientTint(
      primary: palette?.primary ?? colors.accent,
      secondary: palette?.secondary ?? colors.sage,
    );
    return TweenAnimationBuilder<_AmbientTint>(
      tween: _AmbientTintTween(end: target),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 900),
      curve: KesongMotion.emphasized,
      builder: (context, tint, _) {
        final top = Color.lerp(colors.bg, tint.primary, dark ? 0.26 : 0.18)!;
        final middle = Color.lerp(
          colors.bg,
          tint.secondary,
          dark ? 0.10 : 0.06,
        )!;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[top, middle, colors.bg],
              stops: const <double>[0, 0.52, 1],
            ),
          ),
          child: CustomPaint(
            painter: _GlowPainter(
              colors: colors,
              tint: tint,
              playing: playing,
              dark: dark,
            ),
          ),
        );
      },
    );
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter({
    required this.colors,
    required this.tint,
    required this.playing,
    required this.dark,
  });

  final KesongColors colors;
  final _AmbientTint tint;
  final bool playing;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final boost = playing ? 1.0 : 0.86;
    final topGlow = Paint()
      ..shader =
          RadialGradient(
            colors: <Color>[
              tint.primary.withValues(alpha: (dark ? 0.24 : 0.19) * boost),
              tint.primary.withValues(alpha: 0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(size.width * 0.86, size.height * 0.10),
              radius: size.width * 0.78,
            ),
          );
    canvas.drawRect(Offset.zero & size, topGlow);

    final bottomGlow = Paint()
      ..shader =
          RadialGradient(
            colors: <Color>[
              tint.secondary.withValues(alpha: (dark ? 0.18 : 0.13) * boost),
              tint.secondary.withValues(alpha: 0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(size.width * 0.08, size.height * 0.86),
              radius: size.width * 0.72,
            ),
          );
    canvas.drawRect(Offset.zero & size, bottomGlow);

    // 封面后方的柔光，让专辑主体和背景连成一体。
    final centerGlow = Paint()
      ..shader =
          RadialGradient(
            colors: <Color>[
              tint.primary.withValues(alpha: (dark ? 0.12 : 0.08) * boost),
              tint.primary.withValues(alpha: 0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(size.width * 0.5, size.height * 0.36),
              radius: size.width * 0.52,
            ),
          );
    canvas.drawRect(Offset.zero & size, centerGlow);
  }

  @override
  bool shouldRepaint(covariant _GlowPainter oldDelegate) {
    return oldDelegate.colors != colors ||
        oldDelegate.tint != tint ||
        oldDelegate.playing != playing ||
        oldDelegate.dark != dark;
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.track,
    required this.activeSource,
    required this.resolverName,
    required this.qualityBitrate,
    required this.qualityPreference,
    required this.buffering,
    required this.status,
    required this.trailing,
    required this.onClose,
  });

  final Track track;
  final MusicSource? activeSource;
  final String? resolverName;
  final int? qualityBitrate;
  final AudioQualityPreference? qualityPreference;
  final bool buffering;
  final PlaybackStatus status;
  final Widget trailing;
  final VoidCallback onClose;

  /// 用实际码率标音质；拿不到码率才退回曲目元数据。
  String get _quality {
    final actual = qualityLabelForBitrate(qualityBitrate);
    if (actual.isNotEmpty) return actual;
    switch (track.quality) {
      case 'flac':
        return '无损';
      case '320k':
        return '高品';
      case '128k':
        return '标准';
      default:
        return '标准';
    }
  }

  String get _subtitle {
    final source = activeSource ?? track.source;
    var base = '${source.label} · $_quality';
    if (resolverName == '离线缓存') {
      base = '${source.label} · 离线缓存 · $_quality';
    } else if (resolverName != null) {
      base = '$base · $resolverName解析';
    } else if (activeSource != null && activeSource != track.source) {
      base = '$base · 换源';
    }
    final degrade = qualityPreference?.degradeHint(qualityBitrate);
    if (degrade != null) base = '$base · $degrade';
    if (status == PlaybackStatus.loading) return '$base · 正在取流';
    if (buffering) return '$base · 缓冲中';
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.sm,
        KesongSpace.xs,
        KesongSpace.sm,
        0,
      ),
      child: Row(
        children: <Widget>[
          KesongIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            iconSize: 17,
            tooltip: '返回',
            onTap: onClose,
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '正在播放',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.muted,
                    letterSpacing: 1.2,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    AnimatedSwitcher(
                      duration: KesongMotion.normal,
                      child: status == PlaybackStatus.loading || buffering
                          ? Container(
                              key: const ValueKey<String>('dot'),
                              width: 6,
                              height: 6,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: colors.accentInk,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    Flexible(
                      child: Text(
                        _subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}

class _PlayerPanel extends StatelessWidget {
  const _PlayerPanel({
    super.key,
    required this.track,
    required this.playing,
    required this.loading,
    required this.buffering,
    required this.isFavorite,
    required this.isDisliked,
    required this.cacheEntry,
    required this.cacheProgress,
    required this.tint,
    required this.reduceMotion,
    required this.clock,
    required this.lyric,
    required this.lyricOffset,
    required this.onToggleLyrics,
    required this.onToggleFavorite,
    required this.onAddToPlaylist,
    required this.onToggleDislike,
    required this.onOpenCache,
  });

  final Track track;
  final bool playing;
  final bool loading;
  final bool buffering;
  final bool isFavorite;
  final bool isDisliked;
  final CacheEntry? cacheEntry;
  final CacheProgress? cacheProgress;
  final Color? tint;
  final bool reduceMotion;
  final PlaybackClock clock;
  final LyricDocument lyric;
  final double lyricOffset;
  final VoidCallback onToggleLyrics;
  final VoidCallback onToggleFavorite;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onToggleDislike;
  final VoidCallback onOpenCache;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final album = (track.album ?? '').trim();
    // 歌曲的专辑字段与歌名相同时（单曲常这样标），只保留歌名，避免连续出现两行同名。
    final showAlbum =
        album.isNotEmpty &&
        album.toLowerCase() != track.title.trim().toLowerCase();
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxHeight;
        final coverSize = math
            .min(constraints.maxWidth - 12, available * 0.52)
            .clamp(140.0, 340.0)
            .toDouble();
        return Column(
          children: <Widget>[
            const Spacer(flex: 3),
            Semantics(
              button: true,
              label: '封面，点一下切换到歌词',
              child: KesongPressable(
                onTap: onToggleLyrics,
                scale: 0.975,
                haptic: false,
                child: _PlayerCover(
                  track: track,
                  coverSize: coverSize,
                  localCoverPath: cacheEntry?.coverPath,
                  tint: tint,
                ),
              ),
            ),
            const Spacer(flex: 2),
            Text(
              track.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontSize: 22,
                height: 1.28,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.inkSoft,
                fontSize: 15,
              ),
            ),
            if (showAlbum) ...<Widget>[
              const SizedBox(height: 3),
              Text(
                album,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
            const SizedBox(height: 10),
            _PlayerLyricPreview(
              lyric: lyric,
              clock: clock,
              offset: lyricOffset,
              onTap: onToggleLyrics,
            ),
            const SizedBox(height: 10),
            _TrackActionsRow(
              isFavorite: isFavorite,
              isDisliked: isDisliked,
              cacheEntry: cacheEntry,
              cacheProgress: cacheProgress,
              reduceMotion: reduceMotion,
              onToggleFavorite: onToggleFavorite,
              onAddToPlaylist: onAddToPlaylist,
              onToggleDislike: onToggleDislike,
              onOpenCache: onOpenCache,
            ),
            const Spacer(flex: 2),
          ],
        );
      },
    );
  }
}

/// 播放页封面下方的两行歌词预览：当前句 + 下一句。
class _PlayerLyricPreview extends StatefulWidget {
  const _PlayerLyricPreview({
    required this.lyric,
    required this.clock,
    required this.offset,
    required this.onTap,
  });

  final LyricDocument lyric;
  final PlaybackClock clock;
  final double offset;
  final VoidCallback onTap;

  @override
  State<_PlayerLyricPreview> createState() => _PlayerLyricPreviewState();
}

class _PlayerLyricPreviewState extends State<_PlayerLyricPreview> {
  final ValueNotifier<int> _index = ValueNotifier<int>(-1);

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_sync);
    _refresh();
  }

  @override
  void didUpdateWidget(covariant _PlayerLyricPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clock != widget.clock) {
      oldWidget.clock.removeListener(_sync);
      widget.clock.addListener(_sync);
    }
    if (oldWidget.lyric != widget.lyric || oldWidget.offset != widget.offset) {
      _refresh();
    }
  }

  @override
  void dispose() {
    widget.clock.removeListener(_sync);
    _index.dispose();
    super.dispose();
  }

  void _sync() {
    if (!mounted) return;
    _refresh();
  }

  void _refresh() {
    if (widget.lyric.isEmpty) {
      if (_index.value != -1) _index.value = -1;
      return;
    }
    final next = widget.lyric.activeIndexAt(
      widget.clock.position,
      offset: widget.offset,
    );
    if (next != _index.value) _index.value = next;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.lyric.isEmpty) return const SizedBox.shrink();
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: '歌词预览，点一下看完整歌词',
      child: KesongPressable(
        onTap: widget.onTap,
        scale: 0.98,
        haptic: false,
        child: SizedBox(
          height: 46,
          child: ValueListenableBuilder<int>(
            valueListenable: _index,
            builder: (context, index, _) {
              final lines = widget.lyric.lines;
              final currentIndex = index >= 0 ? index : 0;
              final nextIndex = currentIndex + 1;
              final currentText = lines[currentIndex].text.trim();
              final nextText = nextIndex < lines.length
                  ? lines[nextIndex].text.trim()
                  : '';
              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    currentText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 15,
                      height: 1.36,
                      fontWeight: FontWeight.w700,
                      color: index >= 0 ? colors.accentInk : colors.muted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    nextText.isEmpty ? ' ' : nextText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 13,
                      height: 1.3,
                      color: colors.muted,
                    ),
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

/// 播放页封面：奶油烘焙是圆角方封面 + 取色柔光；琉璃果冻是「玻璃唱片」。
class _PlayerCover extends StatelessWidget {
  const _PlayerCover({
    required this.track,
    required this.coverSize,
    required this.localCoverPath,
    required this.tint,
  });

  final Track track;
  final double coverSize;
  final String? localCoverPath;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final jelly = colors.isJelly;
    final dark = colors.bg.computeLuminance() < 0.25;
    final glow = BoxShadow(
      color: tint != null
          ? tint!.withValues(alpha: dark ? 0.30 : 0.22)
          : colors.accent.withValues(alpha: dark ? 0.28 : 0.18),
      blurRadius: 62,
      spreadRadius: 2,
      offset: const Offset(0, 18),
    );
    final lyricPill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: colors.glassStrong,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        border: Border.all(color: jelly ? colors.glassLine : colors.line),
        boxShadow: <BoxShadow>[
          if (jelly)
            BoxShadow(
              color: colors.shadowSoft,
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.lyrics_rounded, size: 15, color: colors.inkSoft),
          const SizedBox(width: 4),
          Text(
            '歌词',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.inkSoft,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );

    if (jelly) {
      // 玻璃唱片：极光柔光晕 + 半透明玻璃环 + 圆形封面。
      return SizedBox(
        width: coverSize,
        height: coverSize,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[
            Container(
              width: coverSize,
              height: coverSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    colors.glassShine,
                    colors.glassLine,
                    colors.glass,
                  ],
                ),
                boxShadow: <BoxShadow>[
                  glow,
                  BoxShadow(
                    color: colors.shadowCard,
                    blurRadius: 42,
                    offset: const Offset(0, 22),
                    spreadRadius: -6,
                  ),
                ],
              ),
              padding: const EdgeInsets.all(9),
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: colors.glassLine.withValues(alpha: 0.9),
                    width: 1.2,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: colors.shadowSoft,
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: ClipOval(
                  child: KesongCoverArt(
                    cover: track.cover,
                    localPath: localCoverPath,
                    size: coverSize - 20,
                    radius: (coverSize - 20) / 2,
                    iconSize: coverSize * 0.26,
                  ),
                ),
              ),
            ),
            Positioned(right: 2, bottom: coverSize * 0.06, child: lyricPill),
          ],
        ),
      );
    }

    // 奶油烘焙：圆角方封面 + 烤色柔光。
    return Container(
      width: coverSize,
      height: coverSize,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(KesongRadius.xxl),
        boxShadow: <BoxShadow>[
          glow,
          BoxShadow(
            color: colors.shadowCard,
            blurRadius: 42,
            offset: const Offset(0, 22),
            spreadRadius: -6,
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          KesongCoverArt(
            cover: track.cover,
            localPath: localCoverPath,
            size: coverSize,
            radius: KesongRadius.xxl,
            iconSize: coverSize * 0.26,
          ),
          Positioned(right: 12, bottom: 12, child: lyricPill),
        ],
      ),
    );
  }
}

class _TrackActionsRow extends StatelessWidget {
  const _TrackActionsRow({
    required this.isFavorite,
    required this.isDisliked,
    required this.cacheEntry,
    required this.cacheProgress,
    required this.reduceMotion,
    required this.onToggleFavorite,
    required this.onAddToPlaylist,
    required this.onToggleDislike,
    required this.onOpenCache,
  });

  final bool isFavorite;
  final bool isDisliked;
  final CacheEntry? cacheEntry;
  final CacheProgress? cacheProgress;
  final bool reduceMotion;
  final VoidCallback onToggleFavorite;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onToggleDislike;
  final VoidCallback onOpenCache;

  @override
  Widget build(BuildContext context) {
    final String cacheLabel;
    final IconData cacheIcon;
    var cacheActive = false;
    if (cacheEntry != null) {
      cacheLabel = '已离线 · ${cacheEntry!.qualityLabel}';
      cacheIcon = Icons.offline_pin_rounded;
      cacheActive = true;
    } else if (cacheProgress?.isActive == true) {
      cacheLabel = cacheProgress!.state == 'queued' ? '排队缓存' : '缓存中';
      cacheIcon = Icons.downloading_rounded;
    } else if (cacheProgress?.isError == true) {
      cacheLabel = '缓存失败';
      cacheIcon = Icons.cloud_off_rounded;
    } else {
      cacheLabel = '自动缓存';
      cacheIcon = Icons.cloud_download_outlined;
    }
    // 四枚药丸用 Wrap：窄屏或系统大字体时自动换行，不会把最后一枚裁到屏幕外。
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 3,
      runSpacing: 6,
      children: <Widget>[
        _PlayerActionPill(
          icon: isFavorite
              ? Icons.favorite_rounded
              : Icons.favorite_border_rounded,
          label: isFavorite ? '已喜欢' : '喜欢',
          active: isFavorite,
          pulseOnActivate: true,
          reduceMotion: reduceMotion,
          onTap: onToggleFavorite,
        ),
        _PlayerActionPill(
          icon: isDisliked
              ? Icons.thumb_down_rounded
              : Icons.thumb_down_outlined,
          label: isDisliked ? '已不喜欢' : '不喜欢',
          active: isDisliked,
          reduceMotion: reduceMotion,
          compact: true,
          onTap: onToggleDislike,
        ),
        _PlayerActionPill(
          icon: Icons.playlist_add_rounded,
          label: '加入歌单',
          onTap: onAddToPlaylist,
        ),
        _PlayerActionPill(
          icon: cacheIcon,
          label: cacheLabel,
          active: cacheActive,
          onTap: onOpenCache,
        ),
      ],
    );
  }
}

class _PlayerActionPill extends StatefulWidget {
  const _PlayerActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.pulseOnActivate = false,
    this.reduceMotion = false,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool pulseOnActivate;
  final bool reduceMotion;

  /// 只显示图标（仍保留读屏标签与长按提示），让四个操作在窄屏也能一行放下。
  final bool compact;

  @override
  State<_PlayerActionPill> createState() => _PlayerActionPillState();
}

class _PlayerActionPillState extends State<_PlayerActionPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    );
    _scale = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 1,
          end: 1.32,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 34,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 1.32,
          end: 0.94,
        ).chain(CurveTween(curve: Curves.easeInOut)),
        weight: 32,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 0.94,
          end: 1,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 34,
      ),
    ]).animate(_pulse);
  }

  @override
  void didUpdateWidget(covariant _PlayerActionPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.pulseOnActivate || widget.reduceMotion) return;
    if (!oldWidget.active && widget.active) {
      _pulse.forward(from: 0);
    } else if (oldWidget.active && !widget.active) {
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final active = widget.active;
    final fg = active ? colors.accentInk : colors.inkSoft;
    final pill = Semantics(
      container: true,
      button: true,
      selected: active,
      label: widget.label,
      excludeSemantics: true,
      child: KesongPressable(
        onTap: widget.onTap,
        scale: 0.94,
        child: AnimatedContainer(
          duration: widget.reduceMotion ? Duration.zero : KesongMotion.normal,
          curve: KesongMotion.emphasized,
          height: 36,
          constraints: BoxConstraints(
            minWidth: 44,
            maxWidth: widget.compact ? 44 : double.infinity,
          ),
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 0 : 6),
          decoration: BoxDecoration(
            color: active ? colors.accentSoft : colors.surfaceAt(0.72),
            borderRadius: BorderRadius.circular(KesongRadius.pill),
            border: Border.all(
              color: active
                  ? colors.accent.withValues(alpha: 0.38)
                  : colors.line,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              ScaleTransition(
                scale: _scale,
                child: Icon(widget.icon, size: 16, color: fg),
              ),
              if (!widget.compact) ...<Widget>[
                const SizedBox(width: 5),
                Text(
                  widget.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!widget.compact) return pill;
    return Tooltip(message: widget.label, child: pill);
  }
}

class _LyricsPanel extends StatelessWidget {
  const _LyricsPanel({
    super.key,
    required this.state,
    required this.clock,
    required this.reduceMotion,
    required this.lyricFontScale,
    required this.onShowCover,
    required this.onCalibrate,
    required this.onSeek,
    required this.onRetryLyric,
  });

  final PlayerState state;
  final PlaybackClock clock;
  final bool reduceMotion;
  final double lyricFontScale;
  final VoidCallback onShowCover;
  final VoidCallback onCalibrate;
  final ValueChanged<double> onSeek;
  final VoidCallback onRetryLyric;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final offset = state.lyricOffset;
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: Row(
            children: <Widget>[
              KesongPillChip(
                label: '封面',
                icon: Icons.photo_library_outlined,
                selected: false,
                dense: true,
                onTap: onShowCover,
              ),
              const Spacer(),
              if (offset.abs() > 0.001) ...<Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: colors.accentSoft,
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                  ),
                  child: Text(
                    '已校准 ${offset > 0 ? '+' : ''}${offset.toStringAsFixed(1)}s',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.accentInk,
                      fontSize: 11,
                    ),
                  ),
                ),
                const SizedBox(width: KesongSpace.xs),
              ],
              KesongPillChip(
                label: '校准',
                icon: Icons.tune_rounded,
                selected: false,
                dense: true,
                onTap: onCalibrate,
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (state.lyricStatus) {
            LyricLoadStatus.ready => Stack(
              children: <Widget>[
                Positioned.fill(
                  child: LyricStage(
                    lyric: state.lyric,
                    clock: clock,
                    offset: offset,
                    reduceMotion: reduceMotion,
                    fontScale: lyricFontScale,
                    onSeek: onSeek,
                    onShowCover: onShowCover,
                  ),
                ),
              ],
            ),
            LyricLoadStatus.loading => const _LyricLoading(),
            LyricLoadStatus.empty => KesongStateView(
              icon: Icons.music_off_rounded,
              mascot: KesongMascotPose.sleep,
              compact: true,
              title: '没有找到歌词',
              message: '这首歌可能是纯音乐，或者音源暂时没有收录歌词。',
            ),
            LyricLoadStatus.error => KesongStateView(
              icon: Icons.cloud_off_rounded,
              mascot: KesongMascotPose.sad,
              compact: true,
              title: '歌词没加载出来',
              message: state.lyricError ?? '网络开小差了，稍后再试试。',
              actionLabel: '重试歌词',
              actionIcon: Icons.refresh_rounded,
              onAction: onRetryLyric,
            ),
            LyricLoadStatus.idle => KesongStateView(
              icon: Icons.lyrics_outlined,
              title: '歌词还没加载',
              message: '点击底部播放按钮继续播放，会自动加载逐字歌词。',
            ),
          },
        ),
        if (state.lyricStatus == LyricLoadStatus.ready)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              '上下拖动预览 · 点箭头跳转 · 轻点返回封面',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.muted.withValues(alpha: 0.72),
                fontSize: 10,
              ),
            ),
          ),
      ],
    );
  }
}

class _LyricLoading extends StatelessWidget {
  const _LyricLoading();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    const widths = <double>[0.46, 0.64, 0.86, 0.58, 0.72, 0.44];
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        for (var i = 0; i < widths.length; i++) ...<Widget>[
          FractionallySizedBox(
            widthFactor: widths[i],
            child: KesongSkeleton(
              height: i == 2 ? 20 : 16,
              radius: KesongRadius.sm,
            ),
          ),
          const SizedBox(height: 18),
        ],
        const SizedBox(height: 4),
        Text(
          '正在找歌词…',
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
      ],
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({
    super.key,
    required this.message,
    required this.detail,
    required this.onRetry,
    required this.onBack,
  });

  final String message;
  final String? detail;
  final VoidCallback onRetry;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.accentSoft,
              ),
              child: Icon(
                Icons.cloud_off_rounded,
                size: 34,
                color: colors.accentInk,
              ),
            ),
            const SizedBox(height: KesongSpace.lg),
            Text(
              '这首歌暂时放不出来',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: KesongSpace.xs),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.inkSoft,
              ),
            ),
            if (detail != null && detail!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: KesongSpace.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: KesongSpace.sm,
                  vertical: KesongSpace.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceAt(0.6),
                  borderRadius: BorderRadius.circular(KesongRadius.sm),
                  border: Border.all(color: colors.lineSoft),
                ),
                child: Text(
                  detail!.trim(),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            const SizedBox(height: KesongSpace.xl),
            KesongPrimaryButton(
              label: '重试',
              icon: Icons.refresh_rounded,
              onTap: onRetry,
              expand: false,
            ),
            const SizedBox(height: KesongSpace.xs),
            KesongGhostButton(label: '返回', onTap: onBack),
          ],
        ),
      ),
    );
  }
}

class _ControlsRow extends StatelessWidget {
  const _ControlsRow({
    required this.playing,
    required this.loading,
    required this.buffering,
    required this.reduceMotion,
    required this.onPrevious,
    required this.onToggle,
    required this.onNext,
  });

  final bool playing;
  final bool loading;
  final bool buffering;
  final bool reduceMotion;
  final VoidCallback onPrevious;
  final VoidCallback onToggle;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _SideControl(
          icon: Icons.skip_previous_rounded,
          tooltip: '上一首',
          semanticLabel: '上一首',
          onTap: onPrevious,
        ),
        const SizedBox(width: KesongSpace.xl),
        Semantics(
          button: true,
          label: loading || buffering ? '正在缓冲' : (playing ? '暂停' : '播放'),
          child: KesongPressable(
            onTap: onToggle,
            scale: 0.92,
            haptic: false,
            child: AnimatedContainer(
              duration: reduceMotion ? Duration.zero : KesongMotion.normal,
              curve: KesongMotion.emphasized,
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: colors.isJelly
                      ? <Color>[colors.accent, colors.accent2]
                      : <Color>[
                          Color.lerp(colors.accent, colors.onAccent, 0.12)!,
                          colors.accentDeep,
                        ],
                ),
                boxShadow: <BoxShadow>[
                  if (!colors.isJelly)
                    // 暖色落影要带一点模糊，避免生硬的硬边月牙被看成错位的重影。
                    BoxShadow(
                      color: colors.accentDeep.withValues(alpha: 0.45),
                      blurRadius: 12,
                      offset: const Offset(0, 6),
                    ),
                  BoxShadow(
                    color: colors.accent.withValues(
                      alpha: playing ? 0.42 : 0.28,
                    ),
                    blurRadius: playing ? 30 : 22,
                    spreadRadius: playing ? 1.5 : 0,
                    offset: Offset(0, playing ? 12 : 9),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: SizedBox(
                width: 76,
                height: 76,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    if (colors.isJelly)
                      // 果冻球的柔光高光：从左上角向圆心渐隐，由圆形裁切。
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            key: const Key('play-button-sheen'),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.center,
                                colors: <Color>[
                                  colors.glassShine.withValues(
                                    alpha: colors.glassShine.a * 0.85,
                                  ),
                                  colors.glassShine.withValues(alpha: 0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    loading || buffering
                        ? SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.6,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                colors.onAccent,
                              ),
                            ),
                          )
                        : AnimatedSwitcher(
                            duration: KesongMotion.fast,
                            transitionBuilder: (child, animation) =>
                                ScaleTransition(
                                  scale: animation,
                                  child: FadeTransition(
                                    opacity: animation,
                                    child: child,
                                  ),
                                ),
                            child: Transform.translate(
                              key: ValueKey<bool>(playing),
                              // play_arrow_rounded 字形包围盒实测比 38dp 图标框。
                              offset: playing
                                  ? Offset.zero
                                  : const Offset(-1, 0),
                              child: Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                key: ValueKey<bool>(playing),
                                size: 38,
                                color: colors.onAccent,
                              ),
                            ),
                          ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: KesongSpace.xl),
        _SideControl(
          icon: Icons.skip_next_rounded,
          tooltip: '下一首',
          semanticLabel: '下一首',
          onTap: onNext,
        ),
      ],
    );
  }
}

class _SideControl extends StatelessWidget {
  const _SideControl({
    required this.icon,
    required this.tooltip,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: semanticLabel,
        child: KesongPressable(
          onTap: onTap,
          scale: 0.88,
          haptic: false,
          child: SizedBox(
            width: 58,
            height: 58,
            child: Icon(icon, size: 38, color: colors.ink),
          ),
        ),
      ),
    );
  }
}

class _UtilitiesRow extends StatelessWidget {
  const _UtilitiesRow({
    required this.state,
    required this.onCycleMode,
    required this.onQueue,
    required this.onSleep,
    required this.onSpeed,
  });

  final PlayerState state;
  final VoidCallback onCycleMode;
  final VoidCallback onQueue;
  final VoidCallback onSleep;
  final VoidCallback onSpeed;

  @override
  Widget build(BuildContext context) {
    final mode = state.mode;
    final modeIcon = switch (mode) {
      PlayMode.order => Icons.format_list_numbered_rounded,
      PlayMode.repeatAll => Icons.repeat_rounded,
      PlayMode.repeatOne => Icons.repeat_one_rounded,
      PlayMode.shuffle => Icons.shuffle_rounded,
    };
    final modeLabel = switch (mode) {
      PlayMode.order => '顺序',
      PlayMode.repeatAll => '循环',
      PlayMode.repeatOne => '单曲',
      PlayMode.shuffle => '随机',
    };
    String sleepLabel = '定时';
    final sleep = state.sleep;
    if (sleep != null) {
      if (sleep.atTrackEnd) {
        sleepLabel = '本曲后';
      } else if (sleep.remaining != null) {
        sleepLabel = formatPlaybackTime(sleep.remaining!.inSeconds.toDouble());
      }
    }
    return Row(
      children: <Widget>[
        Expanded(
          child: _UtilityButton(
            icon: modeIcon,
            label: modeLabel,
            semanticLabel: '播放模式：${mode.label}，点按切换',
            onTap: onCycleMode,
          ),
        ),
        Expanded(
          child: _UtilityButton(
            icon: Icons.queue_music_rounded,
            label: '队列 ${state.queue.length}',
            semanticLabel: '播放队列',
            onTap: onQueue,
          ),
        ),
        Expanded(
          child: _UtilityButton(
            icon: Icons.timer_outlined,
            label: sleepLabel,
            active: sleep != null,
            semanticLabel: '睡眠定时',
            onTap: onSleep,
          ),
        ),
        Expanded(
          child: _UtilityButton(
            icon: Icons.speed_rounded,
            label: formatSpeed(state.speed),
            active: (state.speed - 1.0).abs() > 0.001,
            semanticLabel: '播放倍速 ${formatSpeed(state.speed)}',
            onTap: onSpeed,
          ),
        ),
      ],
    );
  }
}

class _UtilityButton extends StatelessWidget {
  const _UtilityButton({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final fg = active ? colors.accentInk : colors.inkSoft;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.94,
        child: SizedBox(
          height: 52,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 21, color: fg),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontSize: 11,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 横向拖拽识别器：记录按下位置，并可在 iOS 封面页把左缘让给系统返回手势。
class _EdgeAwareHorizontalDragGestureRecognizer
    extends HorizontalDragGestureRecognizer {
  _EdgeAwareHorizontalDragGestureRecognizer({super.debugOwner});

  double Function()? ignoredLeftZone;

  Offset _downPosition = Offset.zero;

  Offset get downPosition => _downPosition;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    final zone = ignoredLeftZone?.call() ?? 0;
    if (zone > 0 && event.position.dx <= zone) {
      return;
    }
    _downPosition = event.position;
    super.addAllowedPointer(event);
  }
}
