import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/features/player/widgets/cover_palette.dart';

Uint8List _rgba(List<(int, int, int, int)> pixels) {
  final out = Uint8List(pixels.length * 4);
  for (var i = 0; i < pixels.length; i++) {
    final (r, g, b, a) = pixels[i];
    out[i * 4] = r;
    out[i * 4 + 1] = g;
    out[i * 4 + 2] = b;
    out[i * 4 + 3] = a;
  }
  return out;
}

void main() {
  group('extractCoverPalette', () {
    test('红色主导的封面提取出红色主色，饱和度与明度落在柔和区间', () {
      final pixels = List<(int, int, int, int)>.filled(16, (235, 50, 40, 255));
      final palette = extractCoverPalette(_rgba(pixels), width: 4, height: 4);
      expect(palette, isNotNull);
      final primary = HSVColor.fromColor(palette!.primary);
      expect(primary.hue, closeTo(0, 12));
      expect(primary.saturation, inInclusiveRange(0.30, 0.66));
      expect(primary.value, inInclusiveRange(0.58, 0.82));
      expect(palette.secondary, isNot(palette.primary));
    });

    test('双主色封面：主色取占比更大的色相，辅助色取明显不同的第二色相', () {
      // 7 蓝 3 黄，模拟常见的撞色专辑封面。
      final pixels = <(int, int, int, int)>[
        ...List<(int, int, int, int)>.filled(7, (40, 80, 220, 255)),
        ...List<(int, int, int, int)>.filled(3, (230, 200, 40, 255)),
      ];
      final palette = extractCoverPalette(_rgba(pixels), width: 5, height: 2);
      expect(palette, isNotNull);
      final primary = HSVColor.fromColor(palette!.primary);
      final secondary = HSVColor.fromColor(palette.secondary);
      expect(primary.hue, inInclusiveRange(205, 250));
      expect(secondary.hue, inInclusiveRange(35, 75));
    });

    test('接近黑白灰的图片没有可提取的主色', () {
      final pixels = List<(int, int, int, int)>.filled(16, (
        128,
        128,
        128,
        255,
      ));
      expect(extractCoverPalette(_rgba(pixels), width: 4, height: 4), isNull);
    });

    test('全透明、尺寸非法或字节不足时安全返回 null', () {
      final transparent = List<(int, int, int, int)>.filled(16, (255, 0, 0, 0));
      expect(
        extractCoverPalette(_rgba(transparent), width: 4, height: 4),
        isNull,
      );
      expect(extractCoverPalette(Uint8List(0), width: 0, height: 4), isNull);
      expect(extractCoverPalette(Uint8List(8), width: 4, height: 4), isNull);
    });
  });

  group('CoverPaletteLoader', () {
    test('没有封面地址时直接返回 null，不发起任何加载', () async {
      CoverPaletteLoader.clearCache();
      expect(await CoverPaletteLoader.load(), isNull);
      expect(await CoverPaletteLoader.load(cover: '  ', localPath: ''), isNull);
    });

    test('本地与网络都不可用时回退 null', () async {
      CoverPaletteLoader.clearCache();
      expect(
        await CoverPaletteLoader.load(
          localPath:
              '/tmp/kesong-palette-not-exists-${DateTime.now().microsecond}.jpg',
        ),
        isNull,
      );
    });
  });
}
