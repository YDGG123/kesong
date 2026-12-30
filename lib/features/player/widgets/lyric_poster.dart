import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/theme/theme.dart';
import '../../../app/theme/tokens.dart';
import '../models/poster_style.dart';
import '../models/track.dart';
import 'cover_art.dart';
import 'cover_palette.dart';

/// 3:4 歌词海报画布（360×480 逻辑设计稿等比缩放）。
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
    PosterStyle.cream => _PosterColors.cream(),
    PosterStyle.midnight => _PosterColors.midnight(),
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

/// 海报自包含配色：全部由 `KesongColors` 令牌派生，不随当前 App 主题变化。
class _PosterColors {
  const _PosterColors({
    required this.bgStart,
    required this.bgEnd,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.accent,
    required this.accentInk,
    required this.accentSoft,
    required this.onAccent,
    required this.sage,
    required this.card,
    required this.cardBorder,
    required this.chipBg,
    required this.chipBorder,
    required this.chipInk,
    required this.decorA,
    required this.decorB,
    required this.dark,
    required this.brandAsset,
  });

  final Color bgStart;
  final Color bgEnd;
  final Color ink;
  final Color inkSoft;
  final Color muted;
  final Color accent;
  final Color accentInk;
  final Color accentSoft;
  final Color onAccent;
  final Color sage;
  final Color card;
  final Color cardBorder;
  final Color chipBg;
  final Color chipBorder;
  final Color chipInk;
  final Color decorA;
  final Color decorB;
  final bool dark;
  final String brandAsset;

  /// 奶油烘焙 · 浅色（`KesongColors.light`）。
  static _PosterColors cream() {
    const t = KesongColors.light;
    return _PosterColors(
      bgStart: t.bg,
      bgEnd: t.bgGlow,
      ink: t.ink,
      inkSoft: t.inkSoft,
      muted: t.muted,
      accent: t.accent,
      accentInk: t.accentInk,
      accentSoft: t.accentSoft,
      onAccent: t.onAccent,
      sage: t.sage,
      card: t.surface,
      cardBorder: t.glassLine,
      chipBg: t.glass,
      chipBorder: t.line,
      chipInk: t.inkSoft,
      decorA: t.warmStart,
      decorB: t.sageStart,
      dark: false,
      brandAsset: 'assets/branding/app_icon.webp',
    );
  }

  /// 琉璃果冻 · 深色「午夜青提」（`KesongColors.jellyDark`）。
  static _PosterColors midnight() {
    const t = KesongColors.jellyDark;
    return _PosterColors(
      bgStart: t.bg,
      bgEnd: Color.lerp(t.bg, Colors.black, 0.26)!,
      ink: t.ink,
      inkSoft: t.inkSoft,
      muted: t.muted,
      accent: t.accent,
      accentInk: t.accentInk,
      accentSoft: t.accentSoft,
      onAccent: t.onAccent,
      sage: t.sage,
      card: t.surfaceSoft,
      cardBorder: t.glassLine,
      chipBg: t.surfaceSoft,
      chipBorder: t.glassLine,
      chipInk: t.inkSoft,
      decorA: t.meshA,
      decorB: t.meshB,
      dark: true,
      brandAsset: 'assets/branding/app_icon_jelly.webp',
    );
  }

  /// 琉璃果冻 · 浅色 + 封面主辅色（`KesongColors.jellyLight` 调淡）。
  static _PosterColors coverTint(CoverPalette? palette) {
    const t = KesongColors.jellyLight;
    final primary = palette?.primary ?? t.accent;
    final secondary = palette?.secondary ?? t.sage;
    // 封面氛围要真的「跟着封面」：首段主色权重约 44%，尾段主辅混色约 34%，
    // 其余用 jellyLight 底色和白色提亮，既保留琉璃浅色皮肤也不会洗成灰白。
    final washedPrimary = Color.lerp(primary, Colors.white, 0.42)!;
    final mixed = Color.lerp(primary, secondary, 0.45)!;
    final washedSecondary = Color.lerp(mixed, Colors.white, 0.55)!;
    return _PosterColors(
      bgStart: Color.lerp(t.bg, washedPrimary, 0.76)!,
      bgEnd: Color.lerp(t.bg, washedSecondary, 0.76)!,
      ink: t.ink,
      inkSoft: t.inkSoft,
      muted: t.muted,
      accent: Color.lerp(primary, t.ink, 0.34)!,
      accentInk: Color.lerp(primary, t.ink, 0.54)!,
      accentSoft: t.accentSoft,
      onAccent: t.onAccent,
      sage: secondary,
      card: Colors.white.withValues(alpha: 0.52),
      cardBorder: Colors.white.withValues(alpha: 0.86),
      chipBg: Colors.white.withValues(alpha: 0.58),
      chipBorder: t.line,
      chipInk: t.inkSoft,
      decorA: primary,
      decorB: secondary,
      dark: false,
      brandAsset: 'assets/branding/app_icon_jelly.webp',
    );
  }
}

/// 顶部品牌行：可颂音乐应用图标 +「可颂音乐」字标 +「此刻听见」胶囊。
class _BrandHeader extends StatelessWidget {
  const _BrandHeader({required this.palette, required this.s});

  final _PosterColors palette;
  final double s;

  @override
  Widget build(BuildContext context) {
    final badgeSize = 24 * s;
    final px = (badgeSize * 3).ceil();
    return Row(
      children: <Widget>[
        Container(
          width: badgeSize,
          height: badgeSize,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(badgeSize * 0.225),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.dark
                    ? Colors.black.withValues(alpha: 0.36)
                    : palette.ink.withValues(alpha: 0.14),
                blurRadius: 6 * s,
                offset: Offset(0, 2 * s),
              ),
            ],
          ),
          child: Image.asset(
            palette.brandAsset,
            width: badgeSize,
            height: badgeSize,
            fit: BoxFit.cover,
            cacheWidth: px,
            cacheHeight: px,
            errorBuilder: (context, error, stackTrace) => ColoredBox(
              color: palette.accentSoft,
              child: Icon(
                Icons.music_note_rounded,
                size: badgeSize * 0.58,
                color: palette.accentInk,
              ),
            ),
          ),
        ),
        SizedBox(width: 7 * s),
        Text(
          '可颂音乐',
          style: _posterText(
            size: 13.5,
            scale: s,
            color: palette.ink,
            weight: FontWeight.w800,
            letterSpacing: 0.6,
            height: 1.1,
          ),
        ),
        const Spacer(),
        Container(
          padding: EdgeInsets.symmetric(horizontal: 10 * s, vertical: 4.5 * s),
          decoration: BoxDecoration(
            color: palette.chipBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: palette.chipBorder, width: 1 * s),
          ),
          child: Text(
            '此刻听见',
            style: _posterText(
              size: 8.6,
              scale: s,
              color: palette.chipInk,
              weight: FontWeight.w600,
              letterSpacing: 1.3,
              height: 1.1,
            ),
          ),
        ),
      ],
    );
  }
}

/// 歌词上方的引号装饰，统一使用强调色。
class _PosterQuote extends StatelessWidget {
  const _PosterQuote({required this.palette, required this.s});

  final _PosterColors palette;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Text(
      '“',
      style: _posterText(
        size: 30,
        scale: s,
        color: palette.accent,
        weight: FontWeight.w900,
        height: 0.72,
      ),
    );
  }
}

/// 主歌词区：引号 + 均分断行的歌词（最多 4 行，超出省略）。
class _PosterLyricBlock extends StatelessWidget {
  const _PosterLyricBlock({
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
        _PosterQuote(palette: palette, s: s),
        SizedBox(height: 4 * s),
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
              height: 1.4,
              letterSpacing: 0.25,
            ),
          ),
        ),
      ],
    );
  }
}

/// 页脚：短横 + 歌名 + 歌手 + 固定品牌语。
class _PosterFooter extends StatelessWidget {
  const _PosterFooter({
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
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 24 * s,
          height: 3 * s,
          decoration: BoxDecoration(
            color: palette.accent,
            borderRadius: BorderRadius.circular(99),
          ),
        ),
        SizedBox(height: 8 * s),
        SizedBox(
          width: double.infinity,
          child: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: _posterText(
              size: 15,
              scale: s,
              color: palette.ink,
              weight: FontWeight.w800,
              letterSpacing: 0.2,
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
              height: 1.3,
            ),
          ),
        ),
        SizedBox(height: 8 * s),
        Text(
          '可颂音乐 · 耳朵的小面包房',
          style: _posterText(
            size: 9.5,
            scale: s,
            color: palette.muted,
            weight: FontWeight.w600,
            height: 1.2,
            letterSpacing: 0.8,
          ),
        ),
      ],
    );
  }
}

// MARK: - 奶油手账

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
    final p = _PosterColors.cream();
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
          CustomPaint(painter: _CreamBackdropPainter(palette: p)),
          Padding(
            padding: EdgeInsets.fromLTRB(20 * s, 20 * s, 20 * s, 16 * s),
            child: Column(
              children: <Widget>[
                _BrandHeader(palette: p, s: s),
                SizedBox(height: 8 * s),
                SizedBox(
                  height: 180 * s,
                  child: _CreamCollage(
                    palette: p,
                    track: track,
                    localCoverPath: localCoverPath,
                    s: s,
                  ),
                ),
                SizedBox(height: 4 * s),
                Expanded(
                  child: Center(
                    child: _CreamLyricNote(palette: p, lyric: lyric, s: s),
                  ),
                ),
                SizedBox(height: 8 * s),
                _PosterFooter(palette: p, track: track, s: s),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 拍立得封面 + 纸胶带 + 酥酥贴纸的手账拼贴。
class _CreamCollage extends StatelessWidget {
  const _CreamCollage({
    required this.palette,
    required this.track,
    required this.localCoverPath,
    required this.s,
  });

  final _PosterColors palette;
  final Track track;
  final String? localCoverPath;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned(
          left: 6 * s,
          top: 8 * s,
          child: Transform.rotate(
            angle: -0.055,
            child: Container(
              width: 152 * s,
              height: 166 * s,
              padding: EdgeInsets.fromLTRB(7 * s, 7 * s, 7 * s, 0),
              decoration: BoxDecoration(
                color: palette.card,
                borderRadius: BorderRadius.circular(22 * s),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: palette.ink.withValues(alpha: 0.13),
                    blurRadius: 22 * s,
                    offset: Offset(0, 10 * s),
                  ),
                  BoxShadow(
                    color: palette.ink.withValues(alpha: 0.05),
                    blurRadius: 4 * s,
                    offset: Offset(0, 1 * s),
                  ),
                ],
              ),
              child: Column(
                children: <Widget>[
                  KesongCoverArt(
                    cover: track.cover,
                    localPath: localCoverPath,
                    size: 138 * s,
                    radius: 16 * s,
                    iconSize: 40 * s,
                    matteColor: palette.card,
                    borderColor: Colors.transparent,
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        '可颂音乐',
                        style: _posterText(
                          size: 8.6,
                          scale: s,
                          color: palette.inkSoft,
                          weight: FontWeight.w700,
                          height: 1.1,
                          letterSpacing: 1.6,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: 2 * s,
          top: 4 * s,
          child: Transform.rotate(
            angle: -0.30,
            child: Container(
              width: 54 * s,
              height: 15 * s,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3 * s),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.45),
                  width: 0.8 * s,
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    palette.accent.withValues(alpha: 0.40),
                    palette.accent.withValues(alpha: 0.62),
                    palette.accent.withValues(alpha: 0.44),
                  ],
                  stops: const <double>[0, 0.5, 1],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 2 * s,
          bottom: 2 * s,
          child: Transform.rotate(
            angle: 0.10,
            child: Container(
              width: 84 * s,
              height: 84 * s,
              padding: EdgeInsets.all(3 * s),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette.card,
                border: Border.all(color: palette.card, width: 3 * s),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: palette.ink.withValues(alpha: 0.16),
                    blurRadius: 16 * s,
                    offset: Offset(0, 8 * s),
                  ),
                ],
              ),
              child: ClipOval(
                child: ColoredBox(
                  color: palette.accentSoft,
                  child: Image.asset(
                    'assets/mascot/cream/hero.webp',
                    fit: BoxFit.contain,
                    cacheWidth: (78 * s * 3).ceil(),
                    errorBuilder: (context, error, stackTrace) =>
                        const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 便签卡：引号 + 歌词。
class _CreamLyricNote extends StatelessWidget {
  const _CreamLyricNote({
    required this.palette,
    required this.lyric,
    required this.s,
  });

  final _PosterColors palette;
  final String lyric;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(8 * s, 8 * s, 8 * s, 10 * s),
      decoration: BoxDecoration(
        color: palette.card.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(20 * s),
        border: Border.all(color: palette.card, width: 1 * s),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.ink.withValues(alpha: 0.10),
            blurRadius: 18 * s,
            offset: Offset(0, 8 * s),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _PosterQuote(palette: palette, s: s),
          SizedBox(height: 2 * s),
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
                letterSpacing: 0.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CreamBackdropPainter extends CustomPainter {
  const _CreamBackdropPainter({required this.palette});

  final _PosterColors palette;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 360;
    final dot = Paint()..color = palette.ink.withValues(alpha: 0.055);
    for (double y = 16 * s; y < size.height; y += 16 * s) {
      for (double x = 16 * s; x < size.width; x += 16 * s) {
        canvas.drawCircle(Offset(x, y), 0.85 * s, dot);
      }
    }
    _drawRadialGlow(
      canvas,
      Offset(size.width * 1.02, size.height * -0.01),
      size.width * 0.46,
      palette.decorA.withValues(alpha: 0.70),
    );
    _drawRadialGlow(
      canvas,
      Offset(size.width * -0.06, size.height * 1.0),
      size.width * 0.42,
      palette.decorB.withValues(alpha: 0.85),
    );
    canvas.drawCircle(
      Offset(size.width * 0.06, size.height * 0.40),
      3 * s,
      Paint()..color = palette.accent.withValues(alpha: 0.35),
    );
    canvas.drawCircle(
      Offset(size.width * 0.92, size.height * 0.36),
      2.2 * s,
      Paint()..color = palette.accent.withValues(alpha: 0.28),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.89, size.height * 0.70),
      5.5 * s,
      palette.accent.withValues(alpha: 0.32),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.07, size.height * 0.11),
      4 * s,
      palette.sage.withValues(alpha: 0.55),
    );
  }

  @override
  bool shouldRepaint(covariant _CreamBackdropPainter oldDelegate) => false;
}

// MARK: - 夜色黑胶（午夜青提）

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
    final p = _PosterColors.midnight();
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
          CustomPaint(painter: _MidnightBackdropPainter(palette: p)),
          Padding(
            padding: EdgeInsets.fromLTRB(22 * s, 20 * s, 22 * s, 16 * s),
            child: Column(
              children: <Widget>[
                _BrandHeader(palette: p, s: s),
                SizedBox(height: 4 * s),
                SizedBox(
                  height: 188 * s,
                  child: Center(
                    child: _MidnightLockup(
                      palette: p,
                      track: track,
                      localCoverPath: localCoverPath,
                      s: s,
                    ),
                  ),
                ),
                SizedBox(height: 2 * s),
                Expanded(
                  child: Center(
                    child: _PosterLyricBlock(palette: p, lyric: lyric, s: s),
                  ),
                ),
                SizedBox(height: 8 * s),
                _PosterFooter(palette: p, track: track, s: s),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 封套 + 抽出半个唱片身的玻璃黑胶。
class _MidnightLockup extends StatelessWidget {
  const _MidnightLockup({
    required this.palette,
    required this.track,
    required this.localCoverPath,
    required this.s,
  });

  final _PosterColors palette;
  final Track track;
  final String? localCoverPath;
  final double s;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 296 * s,
      height: 184 * s,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned(
            left: 110 * s,
            top: 18 * s,
            child: _VinylDisc(size: 150 * s, s: s, palette: palette),
          ),
          Positioned(
            left: 6 * s,
            top: 6 * s,
            child: Transform.rotate(
              angle: -0.03,
              child: Container(
                padding: EdgeInsets.all(6 * s),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26 * s),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[
                      Color.lerp(palette.bgStart, Colors.white, 0.12)!,
                      Color.lerp(palette.bgStart, Colors.black, 0.30)!,
                    ],
                  ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                    width: 1 * s,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 24 * s,
                      offset: Offset(0, 14 * s),
                    ),
                  ],
                ),
                child: KesongCoverArt(
                  cover: track.cover,
                  localPath: localCoverPath,
                  size: 130 * s,
                  radius: 21 * s,
                  iconSize: 38 * s,
                  matteColor: Colors.transparent,
                  borderColor: Colors.transparent,
                ),
              ),
            ),
          ),
          Positioned(
            right: 4 * s,
            top: 2 * s,
            child: _PosterSparkle(
              color: palette.accent.withValues(alpha: 0.55),
              size: 9 * s,
            ),
          ),
          Positioned(
            left: 0,
            bottom: 12 * s,
            child: _PosterSparkle(
              color: palette.decorB.withValues(alpha: 0.55),
              size: 7 * s,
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
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: <Color>[
            Color.lerp(palette.bgStart, Colors.white, 0.10)!,
            Color.lerp(palette.bgStart, Colors.black, 0.36)!,
            Color.lerp(palette.bgStart, Colors.black, 0.62)!,
          ],
          stops: const <double>[0.0, 0.58, 1.0],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.50),
            blurRadius: 22 * s,
            offset: Offset(5 * s, 10 * s),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          CustomPaint(painter: _VinylSheenPainter(palette: palette)),
          Center(
            child: Container(
              width: 58 * s,
              height: 58 * s,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    Color.lerp(palette.accent, Colors.white, 0.35)!,
                    palette.accent,
                  ],
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.22),
                  width: 1.2 * s,
                ),
              ),
              child: Center(
                child: Container(
                  width: 10 * s,
                  height: 10 * s,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color.lerp(palette.bgStart, Colors.black, 0.32),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.25),
                      width: 0.8 * s,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VinylSheenPainter extends CustomPainter {
  const _VinylSheenPainter({required this.palette});

  final _PosterColors palette;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = size.shortestSide / 2;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, size.width * 0.008)
      ..color = Colors.white.withValues(alpha: 0.07);
    for (final fraction in <double>[0.93, 0.84, 0.75, 0.66, 0.57, 0.48]) {
      canvas.drawCircle(center, maxR * fraction, ring);
    }
    // 唱片纹路上的薄荷色高光弧，呼应琉璃果冻的玻璃质感。
    final sheen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.4, size.width * 0.022)
      ..color = Colors.white.withValues(alpha: 0.14);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: maxR * 0.86),
      -2.5,
      0.75,
      false,
      sheen,
    );
    final accentArc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.2, size.width * 0.016)
      ..color = palette.accent.withValues(alpha: 0.34);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: maxR * 0.88),
      0.55,
      0.5,
      false,
      accentArc,
    );
    canvas.drawCircle(
      center,
      maxR * 0.40,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, size.width * 0.012)
        ..color = palette.accent.withValues(alpha: 0.32),
    );
    // 外沿一圈细亮边，让黑胶在深色背景上仍有轮廓。
    final rim = size.width / 360;
    canvas.drawCircle(
      center,
      maxR - 0.8 * rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2 * rim
        ..color = Colors.white.withValues(alpha: 0.10),
    );
  }

  @override
  bool shouldRepaint(covariant _VinylSheenPainter oldDelegate) => false;
}

class _MidnightBackdropPainter extends CustomPainter {
  const _MidnightBackdropPainter({required this.palette});

  final _PosterColors palette;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 360;
    _drawRadialGlow(
      canvas,
      Offset(size.width * 0.92, size.height * 0.04),
      size.width * 0.66,
      palette.decorA.withValues(alpha: 0.30),
    );
    _drawRadialGlow(
      canvas,
      Offset(size.width * 0.02, size.height * 0.96),
      size.width * 0.62,
      palette.decorB.withValues(alpha: 0.14),
    );
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2 * s
      ..color = Colors.white.withValues(alpha: 0.05);
    for (final fraction in <double>[0.52, 0.62, 0.72]) {
      canvas.drawCircle(
        Offset(size.width * 1.02, size.height * 1.02),
        size.width * fraction,
        groove,
      );
    }
    const stars = <Offset>[
      Offset(0.11, 0.22),
      Offset(0.83, 0.14),
      Offset(0.92, 0.55),
      Offset(0.07, 0.62),
      Offset(0.78, 0.86),
      Offset(0.20, 0.90),
    ];
    for (var i = 0; i < stars.length; i++) {
      canvas.drawCircle(
        Offset(stars[i].dx * size.width, stars[i].dy * size.height),
        (i.isEven ? 1.5 : 1.1) * s,
        Paint()..color = Colors.white.withValues(alpha: i.isEven ? 0.34 : 0.20),
      );
    }
    _drawSparkle(
      canvas,
      Offset(size.width * 0.12, size.height * 0.79),
      5 * s,
      palette.accent.withValues(alpha: 0.35),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.90, size.height * 0.66),
      4 * s,
      Colors.white.withValues(alpha: 0.28),
    );
  }

  @override
  bool shouldRepaint(covariant _MidnightBackdropPainter oldDelegate) => false;
}

// MARK: - 封面氛围（琉璃果冻玻璃卡）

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
          CustomPaint(painter: _CoverTintBackdropPainter(palette: p)),
          Padding(
            padding: EdgeInsets.all(12 * s),
            child: Container(
              padding: EdgeInsets.fromLTRB(16 * s, 14 * s, 16 * s, 14 * s),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(34 * s),
                border: Border.all(color: p.cardBorder, width: 1.2 * s),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: p.ink.withValues(alpha: 0.12),
                    blurRadius: 26 * s,
                    offset: Offset(0, 12 * s),
                  ),
                ],
              ),
              child: Column(
                children: <Widget>[
                  _BrandHeader(palette: p, s: s),
                  SizedBox(height: 4 * s),
                  SizedBox(
                    height: 136 * s,
                    child: Center(
                      child: _CoverTintHero(
                        palette: p,
                        track: track,
                        localCoverPath: localCoverPath,
                        s: s,
                      ),
                    ),
                  ),
                  SizedBox(height: 2 * s),
                  Expanded(
                    child: Center(
                      child: _PosterLyricBlock(palette: p, lyric: lyric, s: s),
                    ),
                  ),
                  SizedBox(height: 6 * s),
                  _PosterFooter(palette: p, track: track, s: s),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 封面 + 主色柔光晕圈。
class _CoverTintHero extends StatelessWidget {
  const _CoverTintHero({
    required this.palette,
    required this.track,
    required this.localCoverPath,
    required this.s,
  });

  final _PosterColors palette;
  final Track track;
  final String? localCoverPath;
  final double s;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: <Widget>[
        Container(
          width: 142 * s,
          height: 142 * s,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: <Color>[
                palette.decorA.withValues(alpha: 0.40),
                palette.decorA.withValues(alpha: 0),
              ],
              stops: const <double>[0.42, 1.0],
            ),
          ),
        ),
        Container(
          padding: EdgeInsets.all(5 * s),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.80),
            borderRadius: BorderRadius.circular(27 * s),
            border: Border.all(color: Colors.white, width: 1.2 * s),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.ink.withValues(alpha: 0.14),
                blurRadius: 20 * s,
                offset: Offset(0, 9 * s),
              ),
            ],
          ),
          child: KesongCoverArt(
            cover: track.cover,
            localPath: localCoverPath,
            size: 110 * s,
            radius: 22 * s,
            iconSize: 34 * s,
            matteColor: Colors.white.withValues(alpha: 0.80),
            borderColor: Colors.transparent,
          ),
        ),
      ],
    );
  }
}

class _CoverTintBackdropPainter extends CustomPainter {
  const _CoverTintBackdropPainter({required this.palette});

  final _PosterColors palette;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 360;
    _drawRadialGlow(
      canvas,
      Offset(size.width * 0.86, size.height * 0.08),
      size.width * 0.58,
      palette.decorA.withValues(alpha: 0.44),
    );
    _drawRadialGlow(
      canvas,
      Offset(size.width * 0.06, size.height * 0.94),
      size.width * 0.60,
      palette.decorB.withValues(alpha: 0.40),
    );
    _drawRadialGlow(
      canvas,
      Offset(size.width * 0.10, size.height * 0.12),
      size.width * 0.30,
      Colors.white.withValues(alpha: 0.36),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.88, size.height * 0.90),
      7 * s,
      Colors.white.withValues(alpha: 0.55),
    );
    _drawSparkle(
      canvas,
      Offset(size.width * 0.10, size.height * 0.30),
      4.5 * s,
      palette.accent.withValues(alpha: 0.30),
    );
  }

  @override
  bool shouldRepaint(covariant _CoverTintBackdropPainter oldDelegate) {
    // 封面氛围的背景色跟封面色板变化；海报组件在同位重建（例如切歌）时
    // 必须重绘，否则会保留上一张封面的背景。
    final old = oldDelegate.palette;
    return old.bgStart != palette.bgStart ||
        old.bgEnd != palette.bgEnd ||
        old.accent != palette.accent ||
        old.decorA != palette.decorA ||
        old.decorB != palette.decorB ||
        old.ink != palette.ink;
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

void _drawRadialGlow(Canvas canvas, Offset center, double radius, Color color) {
  final paint = Paint()
    ..shader = RadialGradient(
      colors: <Color>[color, color.withValues(alpha: 0)],
    ).createShader(Rect.fromCircle(center: center, radius: radius));
  canvas.drawRect(Rect.fromCircle(center: center, radius: radius), paint);
}

class _PosterSparkle extends StatelessWidget {
  const _PosterSparkle({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _SparklePainter(color)),
    );
  }
}

class _SparklePainter extends CustomPainter {
  const _SparklePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    _drawSparkle(
      canvas,
      size.center(Offset.zero),
      size.shortestSide / 2,
      color,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklePainter oldDelegate) =>
      oldDelegate.color != color;
}
