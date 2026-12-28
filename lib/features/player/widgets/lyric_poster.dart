import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/theme/theme.dart';
import '../models/poster_style.dart';
import '../models/track.dart';
import 'cover_art.dart';
import 'cover_palette.dart';

/// 3:4 歌词海报画布（360×480 逻辑设计稿等比缩放）。
///
/// 同一份组件既用于弹层预览，也用于 RepaintBoundary 导出 1080×1440 PNG，
/// 所见即所得；三种风格都使用自包含配色，不依赖当前 App 亮暗主题。
class LyricPoster extends StatelessWidget {
  const LyricPoster({
    super.key,
    required this.style,
    required this.track,
    required this.lyric,
    this.palette,
    this.localCoverPath,
  });

  final PosterStyle style;
  final Track track;
  final String lyric;
  final CoverPalette? palette;
  final String? localCoverPath;

  @override
  Widget build(BuildContext context) {
    final line = lyric.trim().isEmpty ? kPosterFallbackLyric : lyric.trim();
    final media = MediaQuery.of(context);
    final screenDpr = media.devicePixelRatio;
    // 海报可能按 3.6 倍导出 1080×1440 PNG；1x 屏幕上也要保证封面按至少
    // 2x 解码（512px），避免导出图里的封面发虚。
    final posterDpr = screenDpr.isFinite && screenDpr >= 2 ? screenDpr : 2.0;
    return MediaQuery(
      data: media.copyWith(devicePixelRatio: posterDpr),
      child: MediaQuery.withNoTextScaling(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 300.0;
            final height = width * 4 / 3;
            final s = width / 360;
            return SizedBox(
              width: width,
              height: height,
              child: switch (style) {
                PosterStyle.cream => _CreamPoster(
                  track: track,
                  lyric: line,
                  localCoverPath: localCoverPath,
                  s: s,
                ),
                PosterStyle.midnight => _MidnightPoster(
                  track: track,
                  lyric: line,
                  localCoverPath: localCoverPath,
                  s: s,
                ),
                PosterStyle.coverTint => _CoverTintPoster(
                  track: track,
                  lyric: line,
                  palette: palette,
                  localCoverPath: localCoverPath,
                  s: s,
                ),
              },
            );
          },
        ),
      ),
    );
  }
}

/// 风格色卡：海报风格选择卡片与预览共用同一套配色。
@immutable
class PosterSwatch {
  const PosterSwatch({
    required this.start,
    required this.end,
    required this.ink,
  });

  final Color start;
  final Color end;
  final Color ink;
}

PosterSwatch posterSwatchFor(PosterStyle style, CoverPalette? palette) {
  final colors = switch (style) {
    PosterStyle.cream => _PosterColors.cream,
    PosterStyle.midnight => _PosterColors.midnight,
    PosterStyle.coverTint => _PosterColors.coverTint(palette),
  };
  return PosterSwatch(
    start: colors.bgStart,
    end: colors.bgEnd,
    ink: colors.ink,
  );
}

TextStyle _posterText({
  required double size,
  required double scale,
  required Color color,
  FontWeight weight = FontWeight.w600,
  double height = 1.35,
  double letterSpacing = 0,
}) {
  return TextStyle(
    fontSize: size * scale,
    fontWeight: weight,
    color: color,
    height: height,
    letterSpacing: letterSpacing * scale,
    fontFamilyFallback: kesongFontFallback,
    leadingDistribution: TextLeadingDistribution.even,
  );
}

class _PosterColors {
  const _PosterColors({
    required this.bgStart,
    required this.bgEnd,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.accent,
    required this.markBg,
    required this.markFg,
    required this.decorA,
    required this.decorB,
  });

  final Color bgStart;
  final Color bgEnd;
  final Color ink;
  final Color inkSoft;
  final Color muted;
  final Color accent;
  final Color markBg;
  final Color markFg;
  final Color decorA;
  final Color decorB;

  static const cream = _PosterColors(
    bgStart: Color(0xFFFFF9F3),
    bgEnd: Color(0xFFFBE8DD),
    ink: Color(0xFF3B2F28),
    inkSoft: Color(0xFF6F6057),
    muted: Color(0xFF8F7F74),
    accent: Color(0xFFD1715A),
    markBg: Color(0xFFD1715A),
    markFg: Color(0xFFFFF8F3),
    decorA: Color(0xFFE5896F),
    decorB: Color(0xFFA8C3B4),
  );

  static const midnight = _PosterColors(
    bgStart: Color(0xFF1B1311),
    bgEnd: Color(0xFF2D1E19),
    ink: Color(0xFFFFF4EC),
    inkSoft: Color(0xFFD8C3B7),
    muted: Color(0xFFA58F83),
    accent: Color(0xFFF3A78F),
    markBg: Color(0xFFF3A78F),
    markFg: Color(0xFF2B1D18),
    decorA: Color(0xFFF3A78F),
    decorB: Color(0xFF8FB3A0),
  );

  factory _PosterColors.coverTint(CoverPalette? palette) {
    final primary = palette?.primary ?? const Color(0xFFE5896F);
    final secondary = palette?.secondary ?? const Color(0xFFA8C3B4);
    const ink = Color(0xFF352A24);
    final accent = Color.lerp(primary, ink, 0.42)!;
    return _PosterColors(
      bgStart: Color.lerp(primary, Colors.white, 0.50)!,
      bgEnd: Color.lerp(secondary, Colors.white, 0.68)!,
      ink: ink,
      inkSoft: const Color(0xFF5C4B41),
      muted: const Color(0xFF7D6C61),
      accent: accent,
      markBg: accent,
      markFg: Colors.white,
      decorA: primary,
      decorB: secondary,
    );
  }
}

class _PosterHeader extends StatelessWidget {
  const _PosterHeader({
    required this.palette,
    required this.trailing,
    required this.s,
  });

  final _PosterColors palette;
  final String trailing;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Container(
          width: 21 * s,
          height: 21 * s,
          decoration: BoxDecoration(
            color: palette.markBg,
            borderRadius: BorderRadius.circular(7.5 * s),
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.music_note_rounded,
            size: 14 * s,
            color: palette.markFg,
          ),
        ),
        SizedBox(width: 6 * s),
        Text(
          '可颂',
          style: _posterText(
            size: 12.5,
            scale: s,
            color: palette.ink,
            weight: FontWeight.w800,
            letterSpacing: 0.4,
          ),
        ),
        const Spacer(),
        Text(
          trailing,
          style: _posterText(
            size: 9,
            scale: s,
            color: palette.muted,
            weight: FontWeight.w600,
            letterSpacing: 1.3,
          ),
        ),
      ],
    );
  }
}

class _PosterQuoteLyric extends StatelessWidget {
  const _PosterQuoteLyric({
    required this.palette,
    required this.lyric,
    required this.s,
  });

  final _PosterColors palette;
  final String lyric;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          '“',
          style: _posterText(
            size: 28,
            scale: s,
            color: palette.accent,
            weight: FontWeight.w800,
            height: 0.86,
          ),
        ),
        SizedBox(height: 3 * s),
        Flexible(
          child: Text(
            posterBalancedLyric(lyric),
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: _posterText(
              size: posterLyricFontSize(lyric),
              scale: s,
              color: palette.ink,
              weight: FontWeight.w700,
              height: 1.42,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );
  }
}

class _PosterFooterInfo extends StatelessWidget {
  const _PosterFooterInfo({
    required this.palette,
    required this.track,
    required this.s,
  });

  final _PosterColors palette;
  final Track track;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Container(
          width: 24 * s,
          height: 3 * s,
          decoration: BoxDecoration(
            color: palette.accent,
            borderRadius: BorderRadius.circular(99),
          ),
        ),
        SizedBox(height: 9 * s),
        SizedBox(
          width: double.infinity,
          child: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: _posterText(
              size: 14.5,
              scale: s,
              color: palette.ink,
              weight: FontWeight.w800,
            ),
          ),
        ),
        SizedBox(height: 2 * s),
        SizedBox(
          width: double.infinity,
          child: Text(
            track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: _posterText(
              size: 11,
              scale: s,
              color: palette.inkSoft,
              weight: FontWeight.w500,
            ),
          ),
        ),
        SizedBox(height: 9 * s),
        Text(
          '可颂 · 耳朵的小面包房',
          style: _posterText(
            size: 9.5,
            scale: s,
            color: palette.muted,
            weight: FontWeight.w600,
            letterSpacing: 0.6,
          ),
        ),
      ],
    );
  }
}

class _CreamPoster extends StatelessWidget {
  const _CreamPoster({
    required this.track,
    required this.lyric,
    required this.localCoverPath,
    required this.s,
  });

  final Track track;
  final String lyric;
  final String? localCoverPath;
  final double s;

  @override
  Widget build(BuildContext context) {
    const p = _PosterColors.cream;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[p.bgStart, p.bgEnd],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          CustomPaint(painter: _CreamDecorPainter(palette: p)),
          Padding(
            padding: EdgeInsets.all(26 * s),
            child: Column(
              children: <Widget>[
                _PosterHeader(palette: p, trailing: '此刻听见', s: s),
                SizedBox(height: 12 * s),
                SizedBox(
                  width: 152 * s,
                  height: 152 * s,
                  child: Transform.rotate(
                    angle: -0.03,
                    child: Container(
                      padding: EdgeInsets.all(7 * s),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(32 * s),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: p.ink.withValues(alpha: 0.13),
                            blurRadius: 26 * s,
                            offset: Offset(0, 12 * s),
                          ),
                        ],
                      ),
                      child: KesongCoverArt(
                        cover: track.cover,
                        localPath: localCoverPath,
                        size: 138 * s,
                        radius: 25 * s,
                        iconSize: 42 * s,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 14 * s),
                Expanded(
                  child: Center(
                    child: _PosterQuoteLyric(palette: p, lyric: lyric, s: s),
                  ),
                ),
                _PosterFooterInfo(palette: p, track: track, s: s),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MidnightPoster extends StatelessWidget {
  const _MidnightPoster({
    required this.track,
    required this.lyric,
    required this.localCoverPath,
    required this.s,
  });

  final Track track;
  final String lyric;
  final String? localCoverPath;
  final double s;

  @override
  Widget build(BuildContext context) {
    const p = _PosterColors.midnight;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[p.bgStart, p.bgEnd],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          CustomPaint(painter: _MidnightDecorPainter(palette: p)),
          Padding(
            padding: EdgeInsets.all(26 * s),
            child: Column(
              children: <Widget>[
                _PosterHeader(palette: p, trailing: '此刻听见', s: s),
                SizedBox(height: 10 * s),
                SizedBox(
                  width: 214 * s,
                  height: 162 * s,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Positioned(
                        left: 64 * s,
                        top: 10 * s,
                        child: _VinylDisc(size: 150 * s, s: s, palette: p),
                      ),
                      Positioned(
                        left: 4 * s,
                        top: 0,
                        child: Container(
                          padding: EdgeInsets.all(6 * s),
                          decoration: BoxDecoration(
                            color: const Color(0xFF33231D),
                            borderRadius: BorderRadius.circular(28 * s),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.35),
                                blurRadius: 26 * s,
                                offset: Offset(0, 12 * s),
                              ),
                            ],
                          ),
                          child: KesongCoverArt(
                            cover: track.cover,
                            localPath: localCoverPath,
                            size: 128 * s,
                            radius: 22 * s,
                            iconSize: 40 * s,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 6 * s),
                Expanded(
                  child: Center(
                    child: _PosterQuoteLyric(palette: p, lyric: lyric, s: s),
                  ),
                ),
                _PosterFooterInfo(palette: p, track: track, s: s),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VinylDisc extends StatelessWidget {
  const _VinylDisc({
    required this.size,
    required this.s,
    required this.palette,
  });

  final double size;
  final double s;
  final _PosterColors palette;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const RadialGradient(
            colors: <Color>[
              Color(0xFF2B1E19),
              Color(0xFF1D1411),
              Color(0xFF100B09),
            ],
            stops: <double>[0.0, 0.55, 1.0],
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 20 * s,
              offset: Offset(4 * s, 8 * s),
            ),
          ],
        ),
        child: CustomPaint(
          painter: _VinylRingsPainter(),
          child: Center(
            child: Container(
              width: 52 * s,
              height: 52 * s,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette.accent,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.18),
                  width: 1.2 * s,
                ),
              ),
              child: Center(
                child: Container(
                  width: 9 * s,
                  height: 9 * s,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xFF1D1411),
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

class _CoverTintPoster extends StatelessWidget {
  const _CoverTintPoster({
    required this.track,
    required this.lyric,
    required this.palette,
    required this.localCoverPath,
    required this.s,
  });

  final Track track;
  final String lyric;
  final CoverPalette? palette;
  final String? localCoverPath;
  final double s;

  @override
  Widget build(BuildContext context) {
    final p = _PosterColors.coverTint(palette);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[p.bgStart, p.bgEnd],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          CustomPaint(painter: _CoverTintDecorPainter(palette: p)),
          Padding(
            padding: EdgeInsets.all(18 * s),
            child: Container(
              padding: EdgeInsets.fromLTRB(20 * s, 17 * s, 20 * s, 15 * s),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.42),
                borderRadius: BorderRadius.circular(30 * s),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.64),
                  width: 1.2 * s,
                ),
              ),
              child: Column(
                children: <Widget>[
                  _PosterHeader(palette: p, trailing: '此刻听见', s: s),
                  SizedBox(height: 9 * s),
                  Container(
                    padding: EdgeInsets.all(5 * s),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.78),
                      borderRadius: BorderRadius.circular(26 * s),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: p.ink.withValues(alpha: 0.12),
                          blurRadius: 22 * s,
                          offset: Offset(0, 10 * s),
                        ),
                      ],
                    ),
                    child: KesongCoverArt(
                      cover: track.cover,
                      localPath: localCoverPath,
                      size: 110 * s,
                      radius: 21 * s,
                      iconSize: 34 * s,
                    ),
                  ),
                  SizedBox(height: 10 * s),
                  Expanded(
                    child: Center(
                      child: _PosterQuoteLyric(palette: p, lyric: lyric, s: s),
                    ),
                  ),
                  _PosterFooterInfo(palette: p, track: track, s: s),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// MARK: - 装饰绘制

void _drawSparkle(Canvas canvas, Offset center, double radius, Color color) {
  final r = radius;
  final path = Path()
    ..moveTo(center.dx, center.dy - r)
    ..quadraticBezierTo(
      center.dx + r * 0.16,
      center.dy - r * 0.16,
      center.dx + r,
      center.dy,
    )
    ..quadraticBezierTo(
      center.dx + r * 0.16,
      center.dy + r * 0.16,
      center.dx,
      center.dy + r,
    )
    ..quadraticBezierTo(
      center.dx - r * 0.16,
      center.dy + r * 0.16,
      center.dx - r,
      center.dy,
    )
    ..quadraticBezierTo(
      center.dx - r * 0.16,
      center.dy - r * 0.16,
      center.dx,
      center.dy - r,
    )
    ..close();
  canvas.drawPath(path, Paint()..color = color);
}

class _CreamDecorPainter extends CustomPainter {
  const _CreamDecorPainter({required this.palette});

  final _PosterColors palette;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 360;
    canvas.drawCircle(
      Offset(size.width * 1.02, -size.height * 0.02),
      size.width * 0.36,
      Paint()..color = palette.decorA.withValues(alpha: 0.15),
    );
    canvas.drawCircle(
      Offset(-size.width * 0.04, size.height * 0.98),
      size.width * 0.34,
      Paint()..color = palette.decorB.withValues(alpha: 0.32),
    );
    canvas.drawCircle(
      Offset(size.width * 0.10, size.height * 0.34),
      3.2 * s,
      Paint()..color = palette.decorA.withValues(alpha: 0.42),
    );
    canvas.drawCircle(
      Offset(size.width * 0.89, size.height * 0.43),
      2.4 * s,
      Paint()..color = palette.decorA.withValues(alpha: 0.34),
    );
    canvas.drawCircle(
      Offset(size.width * 0.13, size.height * 0.76),
      2.2 * s,
      Paint()..color = palette.decorB.withValues(alpha: 0.65),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.87, size.height * 0.72),
      6.5 * s,
      palette.decorA.withValues(alpha: 0.46),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.08, size.height * 0.14),
      4.5 * s,
      palette.decorB.withValues(alpha: 0.72),
    );
    final arcPaint = Paint()
      ..color = palette.decorA.withValues(alpha: 0.22)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * s
      ..strokeCap = StrokeCap.round;
    final arc = Path()
      ..moveTo(size.width * 0.78, size.height * 0.92)
      ..quadraticBezierTo(
        size.width * 0.86,
        size.height * 0.88,
        size.width * 0.92,
        size.height * 0.81,
      );
    canvas.drawPath(arc, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _CreamDecorPainter oldDelegate) =>
      oldDelegate.palette != palette;
}

class _MidnightDecorPainter extends CustomPainter {
  const _MidnightDecorPainter({required this.palette});

  final _PosterColors palette;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 360;
    final topGlow = Paint()
      ..shader =
          RadialGradient(
            colors: <Color>[
              palette.decorA.withValues(alpha: 0.28),
              palette.decorA.withValues(alpha: 0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(size.width * 0.90, size.height * 0.06),
              radius: size.width * 0.62,
            ),
          );
    canvas.drawRect(Offset.zero & size, topGlow);

    final bottomGlow = Paint()
      ..shader =
          RadialGradient(
            colors: <Color>[
              palette.decorB.withValues(alpha: 0.20),
              palette.decorB.withValues(alpha: 0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(size.width * 0.06, size.height * 0.92),
              radius: size.width * 0.64,
            ),
          );
    canvas.drawRect(Offset.zero & size, bottomGlow);

    const stars = <Offset>[
      Offset(0.13, 0.19),
      Offset(0.84, 0.12),
      Offset(0.91, 0.47),
      Offset(0.08, 0.55),
      Offset(0.74, 0.83),
      Offset(0.22, 0.86),
    ];
    for (var i = 0; i < stars.length; i++) {
      canvas.drawCircle(
        Offset(stars[i].dx * size.width, stars[i].dy * size.height),
        (i.isEven ? 1.5 : 1.1) * s,
        Paint()..color = Colors.white.withValues(alpha: i.isEven ? 0.42 : 0.25),
      );
    }
    _drawSparkle(
      canvas,
      Offset(size.width * 0.15, size.height * 0.77),
      5.5 * s,
      palette.decorA.withValues(alpha: 0.45),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.88, size.height * 0.64),
      4.2 * s,
      Colors.white.withValues(alpha: 0.38),
    );
  }

  @override
  bool shouldRepaint(covariant _MidnightDecorPainter oldDelegate) =>
      oldDelegate.palette != palette;
}

class _CoverTintDecorPainter extends CustomPainter {
  const _CoverTintDecorPainter({required this.palette});

  final _PosterColors palette;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 360;
    canvas.drawCircle(
      Offset(size.width * 0.92, size.height * 0.10),
      size.width * 0.36,
      Paint()..color = palette.decorA.withValues(alpha: 0.22),
    );
    canvas.drawCircle(
      Offset(size.width * 0.04, size.height * 0.90),
      size.width * 0.34,
      Paint()..color = palette.decorB.withValues(alpha: 0.36),
    );
    canvas.drawCircle(
      Offset(size.width * 0.10, size.height * 0.20),
      size.width * 0.18,
      Paint()..color = Colors.white.withValues(alpha: 0.24),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.87, size.height * 0.86),
      7 * s,
      Colors.white.withValues(alpha: 0.58),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.10, size.height * 0.66),
      4.5 * s,
      palette.accent.withValues(alpha: 0.34),
    );
  }

  @override
  bool shouldRepaint(covariant _CoverTintDecorPainter oldDelegate) =>
      oldDelegate.palette != palette;
}

class _VinylRingsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = size.shortestSide / 2;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, size.width * 0.008)
      ..color = Colors.white.withValues(alpha: 0.09);
    for (final fraction in <double>[0.88, 0.78, 0.68, 0.58, 0.48]) {
      canvas.drawCircle(center, maxR * fraction, ring);
    }
    final shine = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.2, size.width * 0.018)
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.12);
    final rect = Rect.fromCircle(center: center, radius: maxR * 0.72);
    canvas.drawArc(rect, -2.45, 0.55, false, shine);
    canvas.drawArc(rect, 0.65, 0.42, false, shine);
  }

  @override
  bool shouldRepaint(covariant _VinylRingsPainter oldDelegate) => false;
}
