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
import '../../core/widgets/kesong_responsive.dart';
import '../../core/haptics.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/active_account.dart';
import '../account/cloud_library_controller.dart';
import '../account/widgets/account_track_tile.dart' show kesongLocalCoverPathOf;
import '../library/cache_controller.dart';
import '../library/models/cache_models.dart';
import '../library/widgets/library_sheets.dart';
import '../plugins/capabilities/plugin_comments_adapter.dart';
import 'engine/playback_clock.dart';
import 'dislike_actions.dart';
import 'dislike_controller.dart';
import 'models/lyric.dart';
import 'models/track.dart';
import 'models/quality_preference.dart';
import 'player_controller.dart';
import 'comment_count_cache.dart';
import 'widgets/comments_sheet.dart';
import 'widgets/cover_art.dart';
import 'widgets/cover_palette.dart';
import 'widgets/lyric_poster_sheet.dart';
import 'widgets/lyric_stage.dart';
import 'widgets/player_progress.dart';
import 'widgets/player_sheets.dart';
import 'widgets/player_source_sheet.dart';
import '../../core/diagnostics/kesong_navigation_log.dart';
import '../audio_effects/audio_effects_controller.dart';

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
    logKesongPlayerPageOpened(instance: identityHashCode(this));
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
    logKesongPlayerPageDisposed(instance: identityHashCode(this));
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
    CoverPaletteLoader.load(
      cover: cover,
      localPath: localPath,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    ).then((palette) {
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
    final audioEffectsEnabled = ref.watch(
      audioEffectsControllerProvider.select((state) => state.enabled),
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
    final isLocalTrack = track.source.id == MusicSource.local.id;
    final compactLandscape = kesongIsCompactLandscape(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final commentsGateway = ref.watch(pluginCommentsGatewayProvider);
    final canOpenComments = commentsGateway.supports(track.source.id);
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
    final effectiveLocalCover =
        kesongLocalCoverPathOf(track) ?? cacheEntry?.coverPath;
    _resolvePalette(
      '${effectiveLocalCover ?? ''}|${track.cover ?? ''}',
      cover: track.cover,
      localPath: effectiveLocalCover,
    );
    Future<void> onToggleFavoriteAction() async {
      var loggedIn = ref.read(activeAccountProvider).state.isLoggedIn;
      if (!loggedIn) {
        loggedIn = await showActiveLoginSheet(context);
        if (!loggedIn || !context.mounted) {
          return;
        }
      }
      try {
        final nowLiked = await ref
            .read(cloudLibraryControllerProvider.notifier)
            .toggleLike(track);
        if (nowLiked) {
          await clearDislikeAfterLike(container, track);
        }
        if (!context.mounted) return;
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(milliseconds: 1400),
              content: Text(nowLiked ? '已加入「我喜欢」' : '已取消喜欢'),
            ),
          );
      } catch (error) {
        if (!context.mounted) return;
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(milliseconds: 1800),
              content: Text('$error'),
            ),
          );
      }
    }

    void onAddToPlaylistAction() => showAddToPlaylistSheet(context, track);
    void onToggleDislikeAction() => toggleDislikeFromUi(
      container: container,
      track: track,
      messenger: ScaffoldMessenger.maybeOf(context),
    );
    void onOpenCacheAction() => context.push('/cache');
    void onOpenAudioEffectsAction() {
      KesongHaptics.tap();
      context.push('/audio-effects');
    }

    void onOpenCommentsAction() {
      KesongHaptics.tap();
      showCommentsSheet(context, track);
    }

    void onOpenPosterAction() {
      if (state.lyricStatus != LyricLoadStatus.ready || state.lyric.isEmpty) {
        return;
      }
      showLyricPosterSheet(
        context,
        track: track,
        lyric: state.lyric,
        initialIndex: state.lyric.activeIndexAt(
          clock.position,
          offset: state.lyricOffset,
        ),
        palette: _palette,
        localCoverPath: kesongLocalCoverPathOf(track) ?? cacheEntry?.coverPath,
      );
    }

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
                    queueOrigin: state.queueOrigin,
                    activeSource: state.playbackSource,
                    resolverName: state.resolverName,
                    resolveNote: state.resolveNote,
                    qualityBitrate: state.playbackBitrate,
                    qualityPreference: state.playbackPreference,
                    qualityOrigin: state.qualityOrigin,
                    buffering: state.buffering,
                    status: state.status,
                    trailing: canOpenComments
                        ? _CommentEntryButton(
                            track: track,
                            gateway: commentsGateway,
                            cache: ref.watch(commentCountCacheProvider),
                            onTap: onOpenCommentsAction,
                          )
                        : SizedBox(
                            width: compactLandscape
                                ? 38
                                : KesongTouch.minTarget,
                          ),
                    onClose: _closePlayer,
                    compact: compactLandscape,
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
                            padding: EdgeInsets.symmetric(
                              horizontal: compactLandscape
                                  ? KesongSpace.md
                                  : KesongGutter.page,
                            ),
                            child: compactLandscape
                                ? _LandscapePlayerStage(
                                    state: state,
                                    track: track,
                                    isLocal: isLocalTrack,
                                    clock: clock,
                                    cacheEntry: cacheEntry,
                                    cacheProgress: cacheProgress,
                                    isFavorite: isFavorite,
                                    isDisliked: isDisliked,
                                    tint: _palette?.primary,
                                    reduceMotion: reduceMotion,
                                    lyricFontScale: lyricFontScale,
                                    showLyrics: _showLyrics,
                                    onToggleLyrics: _toggleLyrics,
                                    onCalibrateLyric: () =>
                                        showLyricOffsetSheet(context),
                                    onOpenPoster: onOpenPosterAction,
                                    onSeek: (seconds) {
                                      controller.seek(seconds);
                                      _kickFrames();
                                    },
                                    onRetryLyric: controller.retryLyric,
                                    onRetryPlay: controller.retry,
                                    onPreviousPlay: () {
                                      controller.previous();
                                      _kickFrames();
                                    },
                                    onTogglePlay: () {
                                      controller.toggle();
                                      _kickFrames();
                                    },
                                    onNextPlay: () {
                                      controller.next();
                                    },
                                    onCycleModePlay: controller.cyclePlayMode,
                                    onOpenQueue: () => showQueueSheet(context),
                                    onBack: _closePlayer,
                                    onToggleFavorite: onToggleFavoriteAction,
                                    onAddToPlaylist: onAddToPlaylistAction,
                                    onToggleDislike: onToggleDislikeAction,
                                    onOpenCache: onOpenCacheAction,
                                    audioEffectsEnabled: audioEffectsEnabled,
                                    onOpenAudioEffects:
                                        onOpenAudioEffectsAction,
                                  )
                                : AnimatedSwitcher(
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
                                        begin: Offset(
                                          0,
                                          isLyrics ? 0.05 : -0.02,
                                        ),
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
                                            key: const ValueKey<String>(
                                              'error',
                                            ),
                                            message:
                                                state.errorMessage ?? '播放出错了',
                                            detail: state.resolveNote,
                                            onRetry: controller.retry,
                                            onBack: _closePlayer,
                                          )
                                        : _showLyrics
                                        ? _LyricsPanel(
                                            key: const ValueKey<String>(
                                              'lyrics',
                                            ),
                                            state: state,
                                            clock: clock,
                                            reduceMotion: reduceMotion,
                                            lyricFontScale: lyricFontScale,
                                            onShowCover: _toggleLyrics,
                                            onCalibrate: () =>
                                                showLyricOffsetSheet(context),
                                            onPoster: onOpenPosterAction,
                                            onSeek: (seconds) {
                                              controller.seek(seconds);
                                              _kickFrames();
                                            },
                                            onRetryLyric: controller.retryLyric,
                                          )
                                        : _PlayerPanel(
                                            key: const ValueKey<String>(
                                              'player',
                                            ),
                                            track: track,
                                            isLocal: isLocalTrack,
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
                                            onToggleFavorite:
                                                onToggleFavoriteAction,
                                            onAddToPlaylist:
                                                onAddToPlaylistAction,
                                            onToggleDislike:
                                                onToggleDislikeAction,
                                            onOpenCache: onOpenCacheAction,
                                            audioEffectsEnabled:
                                                audioEffectsEnabled,
                                            onOpenAudioEffects:
                                                onOpenAudioEffectsAction,
                                          ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!compactLandscape)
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
                            compact: false,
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
                            compact: false,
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

/// 手机横屏播放页双栏舞台：左侧封面（歌词态附歌名艺人），右侧控制面板或完整歌词。
class _LandscapePlayerStage extends StatelessWidget {
  const _LandscapePlayerStage({
    required this.state,
    required this.track,
    this.isLocal = false,
    required this.clock,
    required this.cacheEntry,
    required this.cacheProgress,
    required this.isFavorite,
    required this.isDisliked,
    required this.tint,
    required this.reduceMotion,
    required this.lyricFontScale,
    required this.showLyrics,
    required this.onToggleLyrics,
    required this.onCalibrateLyric,
    required this.onOpenPoster,
    required this.onSeek,
    required this.onRetryLyric,
    required this.onRetryPlay,
    required this.onPreviousPlay,
    required this.onTogglePlay,
    required this.onNextPlay,
    required this.onCycleModePlay,
    required this.onOpenQueue,
    required this.onBack,
    required this.onToggleFavorite,
    required this.onAddToPlaylist,
    required this.onToggleDislike,
    required this.onOpenCache,
    required this.audioEffectsEnabled,
    required this.onOpenAudioEffects,
  });

  final PlayerState state;
  final Track track;
  final bool isLocal;
  final PlaybackClock clock;
  final CacheEntry? cacheEntry;
  final CacheProgress? cacheProgress;
  final bool isFavorite;
  final bool isDisliked;
  final Color? tint;
  final bool reduceMotion;
  final double lyricFontScale;
  final bool showLyrics;
  final VoidCallback onToggleLyrics;
  final VoidCallback onCalibrateLyric;
  final VoidCallback onOpenPoster;
  final ValueChanged<double> onSeek;
  final VoidCallback onRetryLyric;
  final VoidCallback onRetryPlay;
  final VoidCallback onPreviousPlay;
  final VoidCallback onTogglePlay;
  final VoidCallback onNextPlay;
  final VoidCallback onCycleModePlay;
  final VoidCallback onOpenQueue;
  final VoidCallback onBack;
  final VoidCallback onToggleFavorite;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onToggleDislike;
  final VoidCallback onOpenCache;
  final bool audioEffectsEnabled;
  final VoidCallback onOpenAudioEffects;

  double get _duration =>
      state.duration > 0 ? state.duration : (track.duration ?? 0);

  String get _qualityBadgeLabel {
    final actual = qualityLabelForBitrate(state.playbackBitrate);
    if (actual.isNotEmpty) return actual;
    final directOriginal =
        state.resolverName == null || state.resolverName == '离线缓存';
    if (!directOriginal) return '';
    switch (track.quality) {
      case 'flac':
        return '无损';
      case '320k':
        return '高品';
      case '128k':
        return '标准';
      default:
        return '';
    }
  }

  String get _modeLabel => switch (state.mode) {
    PlayMode.order => '顺序',
    PlayMode.repeatAll => '循环',
    PlayMode.repeatOne => '单曲',
    PlayMode.shuffle => '随机',
  };

  IconData get _modeIcon => switch (state.mode) {
    PlayMode.order => Icons.format_list_numbered_rounded,
    PlayMode.repeatAll => Icons.repeat_rounded,
    PlayMode.repeatOne => Icons.repeat_one_rounded,
    PlayMode.shuffle => Icons.shuffle_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final lyric = state.lyricStatus == LyricLoadStatus.ready
        ? state.lyric
        : const LyricDocument.empty();
    return Row(
      key: const Key('player-landscape-layout'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (showLyrics) ...<Widget>[
          Expanded(flex: 45, child: _buildLyricsArea()),
          const SizedBox(width: KesongSpace.md),
          Expanded(
            flex: 55,
            child: Center(
              child: _buildConsoleCard(context, compactAdaptive: true),
            ),
          ),
        ] else ...<Widget>[
          Expanded(flex: 40, child: _buildCoverColumn(context, lyric)),
          const SizedBox(width: KesongSpace.lg),
          Expanded(flex: 60, child: Center(child: _buildConsoleCard(context))),
        ],
      ],
    );
  }

  Widget _buildLyricsArea() {
    return _LyricsPanel(
      key: const ValueKey<String>('lyrics'),
      state: state,
      clock: clock,
      reduceMotion: reduceMotion,
      lyricFontScale: lyricFontScale,
      onShowCover: onToggleLyrics,
      onCalibrate: onCalibrateLyric,
      onPoster: onOpenPoster,
      onSeek: onSeek,
      onRetryLyric: onRetryLyric,
    );
  }

  Widget _buildCoverColumn(BuildContext context, LyricDocument lyric) {
    final showPreview = !lyric.isEmpty;
    return LayoutBuilder(
      builder: (context, constraints) {
        final previewH = showPreview ? 56.0 : 0.0;
        final coverSize = math
            .min(
              math.min(248.0, constraints.maxWidth - 8),
              math.max(96.0, constraints.maxHeight - previewH - 20),
            )
            .clamp(96.0, 248.0)
            .toDouble();
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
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
                      localCoverPath:
                          kesongLocalCoverPathOf(track) ??
                          cacheEntry?.coverPath,
                      tint: tint,
                    ),
                  ),
                ),
                if (showPreview) ...<Widget>[
                  const SizedBox(height: KesongSpace.md),
                  SizedBox(
                    width: math.max(coverSize, 180.0),
                    child: _PlayerLyricPreview(
                      lyric: lyric,
                      clock: clock,
                      offset: state.lyricOffset,
                      onTap: onToggleLyrics,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// 画板 05B-02：右栏圆角玻璃控制台卡（歌名+音质胶囊 / 艺人 / 进度 / 聚拢 5 钮 / 工具胶囊排）。
  Widget _buildConsoleCard(
    BuildContext context, {
    bool compactAdaptive = false,
  }) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    // 播放页不展示专辑名：各平台专辑字段质量不一（QQ 有时与歌名/歌手重复），只保留歌手与缓存状态。
    final subParts = <String>[track.artist];
    if (cacheEntry != null) {
      subParts.add(cacheEntry!.downloaded ? '已离线缓存' : '已缓存');
    }
    final qualityLabel = _qualityBadgeLabel;

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrowCard = compactAdaptive && constraints.maxWidth < 260;
        final hPad = narrowCard ? 14.0 : 20.0;
        final innerWidth = constraints.maxWidth - hPad * 2;
        final useMiniTransport = compactAdaptive && innerWidth < 310;
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.min(constraints.maxHeight, 236.0),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 452),
                child: KesongCard(
                  radius: KesongRadius.xxl,
                  padding: narrowCard
                      ? const EdgeInsets.fromLTRB(14, 12, 14, 10)
                      : const EdgeInsets.fromLTRB(20, 16, 20, 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (qualityLabel.isNotEmpty) ...<Widget>[
                            const SizedBox(width: KesongSpace.xs),
                            _LandQualityBadge(label: qualityLabel),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.inkSoft,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: KesongSpace.xs),
                      PlayerProgress(
                        clock: clock,
                        duration: _duration,
                        onSeek: onSeek,
                      ),
                      const SizedBox(height: KesongSpace.xs),
                      _buildMainTransport(context, mini: useMiniTransport),
                      const SizedBox(height: KesongSpace.xs),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 5,
                        runSpacing: 0,
                        children: <Widget>[
                          if (!isLocal)
                            _LandToolChip(
                              label: isFavorite ? '已喜欢' : '喜欢',
                              icon: isFavorite
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              active: isFavorite,
                              onTap: onToggleFavorite,
                            ),
                          if (!isLocal)
                            _LandToolChip(
                              tooltip: isDisliked ? '取消不喜欢' : '不喜欢',
                              icon: isDisliked
                                  ? Icons.thumb_down_rounded
                                  : Icons.thumb_down_outlined,
                              active: isDisliked,
                              onTap: onToggleDislike,
                            ),
                          if (!isLocal)
                            _LandToolChip(
                              label: '加入歌单',
                              icon: Icons.playlist_add_rounded,
                              onTap: onAddToPlaylist,
                            ),
                          _LandToolChip(
                            key: const ValueKey<String>(
                              'player-landscape-audio-effects-chip',
                            ),
                            label: '音效',
                            icon: Icons.tune_rounded,
                            active: audioEffectsEnabled,
                            onTap: onOpenAudioEffects,
                          ),
                          _LandToolChip(
                            key: const ValueKey<String>(
                              'player-landscape-more-chip',
                            ),
                            label: '更多',
                            icon: Icons.more_horiz_rounded,
                            active:
                                state.sleep != null ||
                                (state.speed - 1.0).abs() > 0.001,
                            onTap: () => showPlayerMoreSheet(context),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMainTransport(BuildContext context, {required bool mini}) {
    void cycleMode() {
      KesongHaptics.selection();
      onCycleModePlay();
    }

    void openQueue() {
      KesongHaptics.selection();
      onOpenQueue();
    }

    if (mini) {
      // 窄控制台卡净宽不足 310pt 时，拆成「聚拢三钮 + 模式/队列双宽胶囊」两行，
      // 避免 5 个 ≥44pt 热区一字排开溢出，热区全部 ≥44pt 且视觉清爽。
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              _SideControl(
                icon: Icons.skip_previous_rounded,
                tooltip: '上一首',
                semanticLabel: '上一首',
                size: 44,
                iconSize: 26,
                onTap: () {
                  KesongHaptics.tap();
                  onPreviousPlay();
                },
              ),
              const SizedBox(width: 10),
              _LandPlayButton(
                playing: state.isPlaying,
                loading: state.isLoading,
                buffering: state.buffering,
                reduceMotion: reduceMotion,
                size: 52,
                onTap: () {
                  KesongHaptics.tap();
                  onTogglePlay();
                },
              ),
              const SizedBox(width: 10),
              _SideControl(
                icon: Icons.skip_next_rounded,
                tooltip: '下一首',
                semanticLabel: '下一首',
                size: 44,
                iconSize: 26,
                onTap: () {
                  KesongHaptics.tap();
                  onNextPlay();
                },
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: <Widget>[
              Expanded(
                child: _LandWidePill(
                  icon: _modeIcon,
                  label: _modeLabel,
                  active: state.mode != PlayMode.order,
                  semanticLabel: '播放模式：$_modeLabel，点按切换',
                  onTap: cycleMode,
                ),
              ),
              const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: _LandWidePill(
                  icon: Icons.queue_music_rounded,
                  label: '队列 ${state.queue.length}',
                  active: false,
                  semanticLabel: '播放队列（${state.queue.length} 首）',
                  onTap: openQueue,
                ),
              ),
            ],
          ),
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _LandCircleBtn(
          icon: _modeIcon,
          tooltip: '播放模式：$_modeLabel，点按切换',
          active: state.mode != PlayMode.order,
          size: 38,
          iconSize: 19,
          onTap: cycleMode,
        ),
        const SizedBox(width: 3),
        _SideControl(
          icon: Icons.skip_previous_rounded,
          tooltip: '上一首',
          semanticLabel: '上一首',
          size: 44,
          iconSize: 28,
          onTap: () {
            KesongHaptics.tap();
            onPreviousPlay();
          },
        ),
        const SizedBox(width: 3),
        _LandPlayButton(
          playing: state.isPlaying,
          loading: state.isLoading,
          buffering: state.buffering,
          reduceMotion: reduceMotion,
          size: 60,
          onTap: () {
            KesongHaptics.tap();
            onTogglePlay();
          },
        ),
        const SizedBox(width: 3),
        _SideControl(
          icon: Icons.skip_next_rounded,
          tooltip: '下一首',
          semanticLabel: '下一首',
          size: 44,
          iconSize: 28,
          onTap: () {
            KesongHaptics.tap();
            onNextPlay();
          },
        ),
        const SizedBox(width: 3),
        _LandCircleBtn(
          icon: Icons.queue_music_rounded,
          badgeText: '${state.queue.length}',
          tooltip: '播放队列（${state.queue.length} 首）',
          active: false,
          size: 38,
          iconSize: 19,
          onTap: openQueue,
        ),
      ],
    );
  }
}

/// 横屏果冻/奶油主播放钮（遵循 play_arrow_rounded -1dp 偏移修正与圆形高光铺满硬规则）。
class _LandPlayButton extends StatelessWidget {
  const _LandPlayButton({
    required this.playing,
    required this.loading,
    required this.buffering,
    required this.reduceMotion,
    required this.size,
    required this.onTap,
  });

  final bool playing;
  final bool loading;
  final bool buffering;
  final bool reduceMotion;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      label: loading || buffering ? '正在缓冲' : (playing ? '暂停' : '播放'),
      child: KesongPressable(
        onTap: onTap,
        scale: 0.92,
        haptic: false,
        child: SizedBox(
          width: math.max(size, KesongTouch.minTarget),
          height: math.max(size, KesongTouch.minTarget),
          child: AnimatedContainer(
            duration: reduceMotion ? Duration.zero : KesongMotion.normal,
            curve: KesongMotion.emphasized,
            width: size,
            height: size,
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
                  BoxShadow(
                    color: colors.accentDeep.withValues(alpha: 0.45),
                    blurRadius: 12,
                    offset: const Offset(0, 6),
                  ),
                BoxShadow(
                  color: colors.accent.withValues(alpha: playing ? 0.42 : 0.28),
                  blurRadius: playing ? 30 : 22,
                  spreadRadius: playing ? 1.5 : 0,
                  offset: Offset(0, playing ? 12 : 9),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                if (colors.isJelly)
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
                if (loading || buffering)
                  SizedBox(
                    width: size * 0.4,
                    height: size * 0.4,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.6,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        colors.onAccent,
                      ),
                    ),
                  )
                else
                  Transform.translate(
                    offset: playing ? Offset.zero : const Offset(-1, 0),
                    child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: size * 0.5,
                      color: colors.onAccent,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 横屏歌词态左卡底部模式/队列宽胶囊（外热区高 44pt，视觉高 36pt）。
class _LandWidePill extends StatelessWidget {
  const _LandWidePill({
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
    final colors = KesongColors.of(context);
    final fg = active ? colors.accentInk : colors.inkSoft;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.96,
        child: SizedBox(
          height: KesongTouch.minTarget,
          child: Center(
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: active ? colors.accentSoft : colors.surfaceAt(0.55),
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(icon, size: 15, color: fg),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LandCircleBtn extends StatelessWidget {
  const _LandCircleBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
    this.badgeText,
    this.size = 42,
    this.iconSize = 20,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  final String? badgeText;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      label: tooltip,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.92,
        child: SizedBox(
          width: KesongTouch.minTarget,
          height: KesongTouch.minTarget,
          child: Center(
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: <Widget>[
                Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: active ? colors.accentSoft : colors.surfaceAt(0.55),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    icon,
                    size: iconSize,
                    color: active ? colors.accentInk : colors.ink,
                  ),
                ),
                if (badgeText != null && badgeText!.isNotEmpty)
                  Positioned(
                    top: -4,
                    right: -6,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 16),
                      height: 16,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: colors.accent,
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                        border: Border.all(color: colors.surface, width: 1.2),
                      ),
                      child: Center(
                        child: Text(
                          badgeText!,
                          style: TextStyle(
                            fontSize: 9,
                            height: 1,
                            fontWeight: FontWeight.w800,
                            color: colors.onAccent,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 横屏控制台统一高度工具胶囊（视觉高 34、外扩热区 44pt，图标-only 时收成圆形小胶囊）。
class _LandToolChip extends StatelessWidget {
  const _LandToolChip({
    super.key,
    required this.icon,
    required this.onTap,
    this.label,
    this.tooltip,
    this.active = false,
  });

  final IconData icon;
  final String? label;
  final String? tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final fg = active ? colors.accentInk : colors.inkSoft;
    final bg = active ? colors.accentSoft : colors.surfaceAt(0.72);
    final borderColor = active
        ? colors.accent.withValues(alpha: 0.3)
        : colors.lineSoft;
    final semantic = tooltip ?? label ?? '';
    return Semantics(
      button: true,
      label: semantic,
      child: KesongPressable(
        onTap: onTap,
        haptic: true,
        scale: 0.95,
        child: SizedBox(
          height: KesongTouch.minTarget,
          child: Align(
            alignment: Alignment.center,
            widthFactor: 1,
            child: Container(
              height: 34,
              padding: EdgeInsets.symmetric(horizontal: label == null ? 0 : 10),
              constraints: BoxConstraints(minWidth: label == null ? 44 : 0),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, size: 15, color: fg),
                  if (label != null) ...<Widget>[
                    const SizedBox(width: 5),
                    Text(
                      label!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 音质/无损纯展示小徽章（不做假按钮，音质标签逻辑与顶栏一致）。
class _LandQualityBadge extends StatelessWidget {
  const _LandQualityBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.high_quality_rounded, size: 12, color: colors.accentInk),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: colors.accentInk,
            ),
          ),
        ],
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
    required this.queueOrigin,
    required this.activeSource,
    required this.resolverName,
    this.resolveNote,
    required this.qualityBitrate,
    required this.qualityPreference,
    required this.qualityOrigin,
    required this.buffering,
    required this.status,
    required this.trailing,
    required this.onClose,
    this.compact = false,
  });

  final Track track;
  final String queueOrigin;
  final MusicSource? activeSource;
  final String? resolverName;
  final String? resolveNote;
  final int? qualityBitrate;
  final AudioQualityPreference? qualityPreference;
  final PlaybackQualityOrigin qualityOrigin;
  final bool buffering;
  final PlaybackStatus status;
  final Widget trailing;
  final VoidCallback onClose;
  final bool compact;

  /// 用实际码率标音质；拿不到码率才退回曲目元数据。
  String get _quality {
    final actual = qualityLabelForBitrate(qualityBitrate);
    if (actual.isNotEmpty) return actual;
    // 只有直连原源才适合拿搜索/详情页的标称音质兜底；
    // 补源、换源或离线缓存可能来自别的音质档位，未知就不标，避免把 320K 误标成无损。
    final directOriginal =
        resolverName == null &&
        (activeSource == null || activeSource == track.source);
    if (!directOriginal) return '';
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
    if (track.source.id == MusicSource.local.id) return '本地音乐';
    final source = activeSource ?? track.source;
    final quality = _quality;
    var base = quality.isEmpty ? source.label : '${source.label} · $quality';
    if (resolverName == '离线缓存') {
      base = quality.isEmpty
          ? '${source.label} · 离线'
          : '${source.label} · 离线 · $quality';
    } else {
      final resolver = compactResolverName(resolverName);
      if (resolver.isNotEmpty) {
        base = '$base · $resolver';
      } else if (activeSource != null && activeSource != track.source) {
        base = '$base · 换源';
      }
    }
    return base;
  }

  String get _originLabel {
    switch (queueOrigin) {
      case 'fm':
        return '私人FM';
      case 'daily':
        return '每日推荐';
      case 'search':
        if (qualityOrigin == PlaybackQualityOrigin.pinned) {
          return '搜索 · 指定';
        }
        if (qualityOrigin == PlaybackQualityOrigin.searchAudition) {
          return '搜索 · 试听';
        }
        return '搜索';
      case 'recent':
        return '最近播放';
      case 'cache':
        return '离线缓存';
      case 'liked':
        return '我喜欢';
      case 'playlist':
        return '歌单';
      case 'normal':
        return '播放列表';
      default:
        return '';
    }
  }

  Widget _originTag(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final label = _originLabel;
    if (label.isEmpty) return const SizedBox.shrink();
    final isSearch = queueOrigin == 'search';
    final isSearchAudition =
        isSearch && qualityOrigin == PlaybackQualityOrigin.searchAudition;
    final isPinned = isSearch && qualityOrigin == PlaybackQualityOrigin.pinned;
    final Color background;
    final Color border;
    final Color foreground;
    if (isPinned) {
      background = colors.warmStart.withValues(alpha: 0.72);
      border = colors.warmEnd.withValues(alpha: 0.5);
      foreground = colors.accentInk;
    } else if (isSearchAudition) {
      background = colors.accentSoft;
      border = colors.accent.withValues(alpha: 0.4);
      foreground = colors.accentInk;
    } else {
      background = colors.surfaceAt(0.58);
      border = colors.glassLine;
      foreground = colors.inkSoft;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: 0.8),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          color: foreground,
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          height: 1.25,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final titleRow = Row(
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
        if (_originLabel.isNotEmpty) ...<Widget>[
          const SizedBox(width: 4),
          _originTag(context),
        ],
        if (compact) ...<Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '·',
              style: TextStyle(color: colors.muted, fontSize: 11),
            ),
          ),
          Flexible(
            child: Text(
              _subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        KesongSpace.sm,
        compact ? 2 : KesongSpace.xs,
        KesongSpace.sm,
        0,
      ),
      child: Row(
        children: <Widget>[
          KesongIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            iconSize: 17,
            size: compact ? 38 : KesongTouch.minTarget,
            tooltip: '返回',
            onTap: onClose,
          ),
          Expanded(
            child: compact
                ? Padding(
                    padding: const EdgeInsets.only(left: KesongSpace.xs),
                    child: titleRow,
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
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
                          if (_originLabel.isNotEmpty) ...<Widget>[
                            const SizedBox(width: 4),
                            _originTag(context),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Semantics(
                        button: true,
                        label: '查看播放音源详情',
                        child: GestureDetector(
                          key: const ValueKey<String>('player-source-summary'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => showPlayerSourceSheet(
                            context,
                            track: track,
                            actualSource: activeSource ?? track.source,
                            resolverName: resolverName,
                            qualityLabel: _quality,
                            bitrate: qualityBitrate,
                            preference: qualityPreference,
                            loading: status == PlaybackStatus.loading,
                            buffering: buffering,
                            resolveNote: resolveNote,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                AnimatedSwitcher(
                                  duration: KesongMotion.normal,
                                  child:
                                      status == PlaybackStatus.loading ||
                                          buffering
                                      ? Container(
                                          key: const ValueKey<String>('dot'),
                                          width: 6,
                                          height: 6,
                                          margin: const EdgeInsets.only(
                                            right: 6,
                                          ),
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
                          ),
                        ),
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

/// 播放页右上角评论入口：圆钮 + 右上角评论数角标。
class _CommentEntryButton extends StatefulWidget {
  const _CommentEntryButton({
    required this.track,
    required this.gateway,
    required this.cache,
    required this.onTap,
  });

  final Track track;
  final PluginCommentsGateway gateway;
  final CommentCountCache cache;
  final VoidCallback onTap;

  @override
  State<_CommentEntryButton> createState() => _CommentEntryButtonState();
}

class _CommentEntryButtonState extends State<_CommentEntryButton> {
  Timer? _debounce;
  int _generation = 0;

  String get _ref =>
      widget.track.ref.isEmpty ? widget.track.id : widget.track.ref;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant _CommentEntryButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.source.id != widget.track.source.id ||
        _refOf(oldWidget.track) != _ref ||
        oldWidget.gateway != widget.gateway) {
      _schedule();
    }
  }

  String _refOf(Track track) => track.ref.isEmpty ? track.id : track.ref;

  void _schedule() {
    _debounce?.cancel();
    final generation = ++_generation;
    final sourceId = widget.track.source.id;
    if (!widget.gateway.supports(sourceId)) return;
    if (widget.cache.read(sourceId, _ref) != null) return;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final page = await widget.gateway.getComments(
          widget.track,
          CommentSort.latest,
          cursor: '',
          limit: 1,
        );
        if (!mounted || generation != _generation) return;
        widget.cache.write(sourceId, _ref, page.total);
      } catch (_) {
        // 角标静默失败：不阻塞播放，也不干扰页面。
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: widget.cache,
      builder: (context, _) {
        final sourceId = widget.track.source.id;
        final label = formatCommentCountBadge(
          widget.cache.read(sourceId, _ref),
        );
        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            KesongIconButton(
              key: const ValueKey<String>('player-comments-entry'),
              icon: Icons.chat_bubble_outline_rounded,
              tooltip: label == null ? '查看评论' : '查看评论，约 $label 条',
              onTap: widget.onTap,
            ),
            if (label != null)
              Positioned(
                top: -3,
                right: -7,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: Container(
                      key: const ValueKey<String>('player-comments-count'),
                      constraints: const BoxConstraints(
                        minWidth: 18,
                        minHeight: 18,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.accent,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: colors.surfaceSolid,
                          width: 1.5,
                        ),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: colors.shadowSoft,
                            blurRadius: 5,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          height: 1.0,
                          fontWeight: FontWeight.w900,
                          color: colors.onAccent,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PlayerPanel extends StatelessWidget {
  const _PlayerPanel({
    super.key,
    required this.track,
    this.isLocal = false,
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
    required this.audioEffectsEnabled,
    required this.onOpenAudioEffects,
  });

  final Track track;
  final bool isLocal;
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
  final bool audioEffectsEnabled;
  final VoidCallback onOpenAudioEffects;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                  localCoverPath:
                      kesongLocalCoverPathOf(track) ?? cacheEntry?.coverPath,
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
            _PlayerArtistLine(
              artist: track.artist,
              cacheEntry: cacheEntry,
              cacheProgress: cacheProgress,
              reduceMotion: reduceMotion,
              onOpenCache: onOpenCache,
            ),
            const SizedBox(height: 10),
            _PlayerLyricPreview(
              lyric: lyric,
              clock: clock,
              offset: lyricOffset,
              onTap: onToggleLyrics,
            ),
            const SizedBox(height: 10),
            _TrackActionsRow(
              isLocal: isLocal,
              isFavorite: isFavorite,
              isDisliked: isDisliked,
              reduceMotion: reduceMotion,
              audioEffectsEnabled: audioEffectsEnabled,
              onToggleFavorite: onToggleFavorite,
              onAddToPlaylist: onAddToPlaylist,
              onToggleDislike: onToggleDislike,
              onOpenAudioEffects: onOpenAudioEffects,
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
        // 直接叠在封面图上，用不透明面板色避免专辑图透出影响小字可读性。
        color: colors.surfaceSolid,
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
                    color: colors.glassLineAt(0.9),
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

class _PlayerArtistLine extends StatelessWidget {
  const _PlayerArtistLine({
    required this.artist,
    required this.cacheEntry,
    required this.cacheProgress,
    required this.reduceMotion,
    required this.onOpenCache,
  });

  final String artist;
  final CacheEntry? cacheEntry;
  final CacheProgress? cacheProgress;
  final bool reduceMotion;
  final VoidCallback onOpenCache;

  ({String label, IconData icon, String semantic, bool error})? _status() {
    final entry = cacheEntry;
    if (entry != null) {
      final label = entry.downloaded ? '已下载' : '已缓存';
      return (
        label: label,
        icon: entry.downloaded
            ? Icons.offline_pin_rounded
            : Icons.cloud_download_outlined,
        semantic: '$label，${entry.qualityLabel}，打开下载与缓存',
        error: false,
      );
    }
    if (cacheProgress?.isActive == true) {
      return (
        label: '缓存中',
        icon: Icons.downloading_rounded,
        semantic: '缓存中，打开下载与缓存',
        error: false,
      );
    }
    if (cacheProgress?.isError == true) {
      return (
        label: '缓存失败',
        icon: Icons.cloud_off_rounded,
        semantic: '缓存失败，打开下载与缓存',
        error: true,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final status = _status();
    final artistText = Text(
      artist,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: colors.inkSoft,
        fontSize: 15,
      ),
    );
    if (status == null) {
      return artistText;
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Flexible(child: artistText),
        const SizedBox(width: 6),
        _PlayerCacheStatusChip(
          label: status.label,
          icon: status.icon,
          semanticLabel: status.semantic,
          error: status.error,
          onTap: onOpenCache,
        ),
      ],
    );
  }
}

class _PlayerCacheStatusChip extends StatelessWidget {
  const _PlayerCacheStatusChip({
    required this.label,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.error = false,
  });

  final String label;
  final IconData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = error ? colors.danger : colors.inkSoft;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: KesongPressable(
          key: const ValueKey<String>('player-cache-status-chip'),
          onTap: onTap,
          haptic: false,
          scale: 0.96,
          button: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: KesongTouch.minTarget,
              minWidth: KesongTouch.minTarget,
            ),
            child: Center(
              widthFactor: 1,
              child: Container(
                height: 24,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: colors.surfaceAt(0.72),
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                  border: Border.all(
                    color: error
                        ? colors.danger.withValues(alpha: 0.35)
                        : colors.lineSoft,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(icon, size: 13, color: fg),
                    const SizedBox(width: 4),
                    Text(
                      label,
                      maxLines: 1,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: fg,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                      ),
                    ),
                    const SizedBox(width: 1),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 14,
                      color: error
                          ? colors.danger.withValues(alpha: 0.8)
                          : colors.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TrackActionsRow extends StatelessWidget {
  const _TrackActionsRow({
    this.isLocal = false,
    required this.isFavorite,
    required this.isDisliked,
    required this.reduceMotion,
    required this.audioEffectsEnabled,
    required this.onToggleFavorite,
    required this.onAddToPlaylist,
    required this.onToggleDislike,
    required this.onOpenAudioEffects,
  });

  final bool isLocal;
  final bool isFavorite;
  final bool isDisliked;
  final bool reduceMotion;
  final bool audioEffectsEnabled;
  final VoidCallback onToggleFavorite;
  final VoidCallback onAddToPlaylist;
  final VoidCallback onToggleDislike;
  final VoidCallback onOpenAudioEffects;

  @override
  Widget build(BuildContext context) {
    // 四枚药丸用 Wrap：窄屏或系统大字体时自动换行，不会把最后一枚裁到屏幕外。
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 3,
      runSpacing: 6,
      children: <Widget>[
        if (!isLocal)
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
        if (!isLocal)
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
        if (!isLocal)
          _PlayerActionPill(
            icon: Icons.playlist_add_rounded,
            label: '加入歌单',
            onTap: onAddToPlaylist,
          ),
        _PlayerActionPill(
          key: const ValueKey<String>('player-audio-effects-pill'),
          icon: Icons.tune_rounded,
          label: '音效',
          active: audioEffectsEnabled,
          reduceMotion: reduceMotion,
          onTap: onOpenAudioEffects,
        ),
      ],
    );
  }
}

class _PlayerActionPill extends StatefulWidget {
  const _PlayerActionPill({
    super.key,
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
          height: KesongTouch.minTarget,
          constraints: BoxConstraints(
            minWidth: KesongTouch.minTarget,
            maxWidth: widget.compact ? KesongTouch.minTarget : double.infinity,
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
    required this.onPoster,
    required this.onSeek,
    required this.onRetryLyric,
  });

  final PlayerState state;
  final PlaybackClock clock;
  final bool reduceMotion;
  final double lyricFontScale;
  final VoidCallback onShowCover;
  final VoidCallback onCalibrate;
  final VoidCallback onPoster;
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
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: KesongSpace.xs,
            runSpacing: 2,
            children: <Widget>[
              KesongPillChip(
                label: '封面',
                icon: Icons.photo_library_outlined,
                selected: false,
                dense: true,
                onTap: onShowCover,
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: KesongSpace.xs,
                runSpacing: 2,
                children: <Widget>[
                  if (offset.abs() > 0.001)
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
                  if (state.lyricStatus == LyricLoadStatus.ready &&
                      !state.lyric.isEmpty)
                    KesongPillChip(
                      key: const ValueKey<String>('lyric-poster-entry'),
                      label: '歌词海报',
                      icon: Icons.auto_awesome_rounded,
                      selected: false,
                      dense: true,
                      onTap: onPoster,
                    ),
                  KesongPillChip(
                    label: '校准',
                    icon: Icons.tune_rounded,
                    selected: false,
                    dense: true,
                    onTap: onCalibrate,
                  ),
                ],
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
                  formatResolveTraceForDisplay(detail),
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
    this.compact = false,
  });

  final bool playing;
  final bool loading;
  final bool buffering;
  final bool reduceMotion;
  final VoidCallback onPrevious;
  final VoidCallback onToggle;
  final VoidCallback onNext;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final playSize = compact ? 60.0 : 76.0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _SideControl(
          icon: Icons.skip_previous_rounded,
          tooltip: '上一首',
          semanticLabel: '上一首',
          size: compact ? 46 : 58,
          iconSize: compact ? 30 : 38,
          onTap: onPrevious,
        ),
        SizedBox(width: compact ? KesongSpace.lg : KesongSpace.xl),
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
              width: playSize,
              height: playSize,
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
                width: playSize,
                height: playSize,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    if (colors.isJelly)
                      // 果冻球的柔光高光：从左上角向圆心渐隐，由圆形裁切，
                      // 取代原先悬浮在圆内的小胶囊（容易被看成多余的 UI 元素）。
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
                              // play_arrow_rounded 字形包围盒实测比 38dp 图标框
                              // 偏右约 1.6dp、纵向基本居中；这里只向左补 1dp，
                              // 保留约 0.6dp 视觉右偏（旧代码额外下沉 2.5dp，
                              // 让播放图标整体偏低）。暂停图标左右对称不补偿。
                              offset: playing
                                  ? Offset.zero
                                  : const Offset(-1, 0),
                              child: Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                key: ValueKey<bool>(playing),
                                size: compact ? 30 : 38,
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
        SizedBox(width: compact ? KesongSpace.lg : KesongSpace.xl),
        _SideControl(
          icon: Icons.skip_next_rounded,
          tooltip: '下一首',
          semanticLabel: '下一首',
          size: compact ? 46 : 58,
          iconSize: compact ? 30 : 38,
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
    this.size = 58,
    this.iconSize = 38,
  });

  final IconData icon;
  final String tooltip;
  final String semanticLabel;
  final VoidCallback onTap;
  final double size;
  final double iconSize;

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
            width: size,
            height: size,
            child: Icon(icon, size: iconSize, color: colors.ink),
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
    this.compact = false,
  });

  final PlayerState state;
  final VoidCallback onCycleMode;
  final VoidCallback onQueue;
  final VoidCallback onSleep;
  final VoidCallback onSpeed;
  final bool compact;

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
            compact: compact,
            label: modeLabel,
            semanticLabel: '播放模式：${mode.label}，点按切换',
            onTap: onCycleMode,
          ),
        ),
        Expanded(
          child: _UtilityButton(
            icon: Icons.queue_music_rounded,
            compact: compact,
            label: '队列 ${state.queue.length}',
            semanticLabel: '播放队列',
            onTap: onQueue,
          ),
        ),
        Expanded(
          child: _UtilityButton(
            icon: Icons.timer_outlined,
            compact: compact,
            label: sleepLabel,
            active: sleep != null,
            semanticLabel: '睡眠定时',
            onTap: onSleep,
          ),
        ),
        Expanded(
          child: _UtilityButton(
            icon: Icons.speed_rounded,
            compact: compact,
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
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool active;
  final bool compact;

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
          height: compact ? 40 : 52,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: compact ? 19 : 21, color: fg),
              SizedBox(height: compact ? 1 : 3),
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
