import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../engine/playback_clock.dart';

String formatPlaybackTime(double seconds) {
  if (!seconds.isFinite || seconds <= 0) return '0:00';
  final total = seconds.floor();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final secs = (total % 60).toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:$secs';
  }
  return '$minutes:$secs';
}

/// 播放页进度条：自绘圆角轨道 + 渐变进度 + 可拖动圆点，触控高度 36。
class PlayerProgress extends StatefulWidget {
  const PlayerProgress({
    super.key,
    required this.clock,
    required this.duration,
    required this.onSeek,
  });

  final PlaybackClock clock;
  final double duration;
  final ValueChanged<double> onSeek;

  @override
  State<PlayerProgress> createState() => _PlayerProgressState();
}

class _PlayerProgressState extends State<PlayerProgress> {
  double? _dragFraction;
  double _trackWidth = 1;

  double get _duration => widget.duration > 0 ? widget.duration : 0;

  void _updateFraction(double localX) {
    final fraction = (localX / _trackWidth).clamp(0.0, 1.0).toDouble();
    setState(() => _dragFraction = fraction);
  }

  void _finishDrag() {
    final fraction = _dragFraction;
    if (fraction == null) return;
    setState(() => _dragFraction = null);
    if (_duration > 0) {
      widget.onSeek(fraction * _duration);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);

    return AnimatedBuilder(
      animation: widget.clock,
      builder: (context, child) {
        final position = _duration > 0
            ? widget.clock.position.clamp(0.0, _duration).toDouble()
            : widget.clock.position;
        final fraction =
            _dragFraction ?? (_duration > 0 ? position / _duration : 0.0);
        final shownTime = _dragFraction != null
            ? _dragFraction! * _duration
            : position;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Semantics(
              slider: true,
              label: '播放进度',
              value:
                  '${formatPlaybackTime(shownTime)} / ${formatPlaybackTime(_duration)}',
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _trackWidth = constraints.maxWidth;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) {
                      if (_duration <= 0) return;
                      final fraction = (details.localPosition.dx / _trackWidth)
                          .clamp(0.0, 1.0);
                      widget.onSeek(fraction * _duration);
                    },
                    onHorizontalDragStart: (details) {
                      if (_duration <= 0) return;
                      _updateFraction(details.localPosition.dx);
                    },
                    onHorizontalDragUpdate: (details) {
                      if (_duration <= 0) return;
                      _updateFraction(details.localPosition.dx);
                    },
                    onHorizontalDragEnd: (_) => _finishDrag(),
                    onHorizontalDragCancel: _finishDrag,
                    child: SizedBox(
                      height: 34,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _ProgressPainter(
                          fraction: fraction,
                          dragging: _dragFraction != null,
                          colors: colors,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Row(
                children: <Widget>[
                  Text(
                    formatPlaybackTime(shownTime),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                      fontSize: 12,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Text(
                    formatPlaybackTime(_duration),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                      fontSize: 12,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ProgressPainter extends CustomPainter {
  _ProgressPainter({
    required this.fraction,
    required this.dragging,
    required this.colors,
  });

  final double fraction;
  final bool dragging;
  final KesongColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    const trackHeight = 5.0;
    final cy = size.height / 2;
    final radius = Radius.circular(trackHeight / 2);
    final trackRect = Rect.fromLTWH(
      0,
      cy - trackHeight / 2,
      size.width,
      trackHeight,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, radius),
      Paint()..color = colors.line,
    );

    final activeWidth = (size.width * fraction.clamp(0.0, 1.0)).toDouble();
    if (activeWidth > 0) {
      final activeRect = Rect.fromLTWH(
        0,
        cy - trackHeight / 2,
        activeWidth,
        trackHeight,
      );
      final activeRRect = RRect.fromRectAndRadius(activeRect, radius);
      if (colors.isJelly) {
        // 青提绿 → 粉渐变 + 柔光，呼应玻璃果冻进度条。
        canvas.drawRRect(
          activeRRect,
          Paint()
            ..color = colors.accent.withValues(alpha: 0.45)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7),
        );
      }
      final activePaint = Paint()
        ..shader = LinearGradient(
          colors: colors.isJelly
              ? <Color>[
                  colors.accent,
                  colors.accent2,
                  Color.lerp(colors.accent2, colors.warmStart, 0.55)!,
                ]
              : <Color>[colors.accent, colors.accentDeep],
        ).createShader(activeRect);
      canvas.drawRRect(activeRRect, activePaint);
    }

    final thumbRadius = dragging ? 8.5 : 7.0;
    final thumbCenter = Offset(
      activeWidth.clamp(0.0, size.width).toDouble(),
      cy,
    );
    // 阴影
    canvas.drawCircle(
      thumbCenter.translate(0, 2),
      thumbRadius + 1,
      Paint()
        ..color = colors.shadowCard
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    if (colors.isJelly) {
      canvas.drawCircle(
        thumbCenter,
        thumbRadius + 4,
        Paint()
          ..color = colors.accent.withValues(alpha: 0.36)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
      );
    }
    canvas.drawCircle(
      thumbCenter,
      thumbRadius + 2.5,
      Paint()..color = colors.surface,
    );
    canvas.drawCircle(thumbCenter, thumbRadius, Paint()..color = colors.accent);
    canvas.drawCircle(
      thumbCenter,
      thumbRadius * 0.42,
      Paint()..color = colors.surface,
    );
  }

  @override
  bool shouldRepaint(covariant _ProgressPainter oldDelegate) {
    return oldDelegate.fraction != fraction ||
        oldDelegate.dragging != dragging ||
        oldDelegate.colors != colors;
  }
}
