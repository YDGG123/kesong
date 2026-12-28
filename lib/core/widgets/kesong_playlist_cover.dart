import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'kesong_image_cache.dart';
import 'kesong_image_headers.dart';
import 'kesong_network_image.dart';

/// 歌单封面：有远端封面就用远端图，没有或加载失败时画一张按歌单名生成的
/// 渐变唱片封面，避免大片空白占位图标。
class KesongPlaylistCover extends StatelessWidget {
  const KesongPlaylistCover({
    super.key,
    required this.name,
    this.cover,
    this.isLike = false,
    this.radius = 0,
    this.iconSize,
  });

  final String name;
  final String? cover;
  final bool isLike;
  final double radius;
  final double? iconSize;

  static const List<List<Color>> _palettes = <List<Color>>[
    <Color>[Color(0xFFF3B99B), Color(0xFFD9785A)],
    <Color>[Color(0xFFAEDFC2), Color(0xFF5F9F7F)],
    <Color>[Color(0xFFC5D9F5), Color(0xFF7593C8)],
    <Color>[Color(0xFFF2D6A2), Color(0xFFC9924F)],
    <Color>[Color(0xFFB5E8DE), Color(0xFF3FAE9D)],
    <Color>[Color(0xFFE9C4E1), Color(0xFFB77BA8)],
  ];

  int get _seed {
    var hash = 0;
    for (final unit in name.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return hash + (isLike ? 1 : 0);
  }

  List<Color> get _gradient {
    if (isLike) {
      return const <Color>[Color(0xFFF0A28E), Color(0xFFC75A45)];
    }
    return _palettes[_seed % _palettes.length];
  }

  String get _initial {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '♪';
    return String.fromCharCode(trimmed.runes.first);
  }

  @override
  Widget build(BuildContext context) {
    final remote = cover?.trim() ?? '';
    final fallback = LayoutBuilder(
      builder: (context, constraints) {
        final d = constraints.biggest.shortestSide;
        final icon = iconSize ?? d * 0.34;
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: _gradient,
                ),
              ),
            ),
            CustomPaint(painter: _CoverArtPainter(_seed)),
            Center(
              child: Icon(
                isLike ? Icons.favorite_rounded : Icons.music_note_rounded,
                size: icon,
                color: Colors.white.withValues(alpha: 0.94),
                shadows: const <Shadow>[
                  Shadow(
                    color: Color(0x33000000),
                    blurRadius: 10,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
            ),
            Positioned(
              right: d * 0.07,
              bottom: -d * 0.08,
              child: Text(
                _initial,
                style: TextStyle(
                  fontSize: d * 0.34,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  color: Colors.white.withValues(alpha: 0.34),
                ),
              ),
            ),
          ],
        );
      },
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: remote.isEmpty
          ? fallback
          : LayoutBuilder(
              builder: (context, constraints) {
                final side = constraints.biggest.shortestSide;
                final decodeSide = side.isFinite && side > 0 ? side : 160.0;
                return Image(
                  image: kesongSizedImageProvider(
                    KesongNetworkImageProvider(
                      remote,
                      headers: kesongImageHeaders(remote),
                    ),
                    width: decodeSide,
                    height: decodeSide,
                  ),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                );
              },
            ),
    );
  }
}

class _CoverArtPainter extends CustomPainter {
  const _CoverArtPainter(this.seed);

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final d = math.min(size.width, size.height);
    final soft = Paint()..color = Colors.white.withValues(alpha: 0.16);
    final softer = Paint()..color = Colors.white.withValues(alpha: 0.1);

    // 右上角唱片圆弧 + 左下角小唱片，营造「可颂唱片」的层叠感。
    canvas.drawCircle(
      Offset(size.width * 0.86, size.height * 0.12),
      d * 0.42,
      soft,
    );
    canvas.drawCircle(
      Offset(size.width * 0.86, size.height * 0.12),
      d * 0.26,
      softer,
    );
    canvas.drawCircle(
      Offset(size.width * 0.07, size.height * 0.94),
      d * 0.34,
      softer,
    );

    // 几道柔和的唱片纹路，按歌单名种子旋转出不同角度。
    final angle = (seed % 12) * math.pi / 24;
    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.5);
    canvas.rotate(angle);
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, d * 0.012);
    canvas.drawLine(Offset(-d, -d * 0.3), Offset(d, -d * 0.3), line);
    canvas.drawLine(Offset(-d, d * 0.42), Offset(d, d * 0.42), line);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CoverArtPainter oldDelegate) => oldDelegate.seed != seed;
}
