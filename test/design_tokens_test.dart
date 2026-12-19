import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';

double _channel(double v) {
  return v <= 0.03928
      ? v / 12.92
      : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
}

double _luminance(Color color) {
  return 0.2126 * _channel(color.r) +
      0.7152 * _channel(color.g) +
      0.0722 * _channel(color.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('iOS 使用原生 Cupertino 转场（自带左缘右滑返回），Android 保持轻淡入转场', () {
    final builders = moeLightTheme.pageTransitionsTheme.builders;
    expect(
      builders[TargetPlatform.iOS],
      isA<CupertinoPageTransitionsBuilder>(),
    );
    expect(builders[TargetPlatform.android], isA<MoePageTransitionsBuilder>());
  });

  group('设计令牌', () {
    test('浅色与深色正文、辅助文字、强调文字满足 WCAG AA', () {
      for (final colors in <MoeColors>[
        MoeColors.light,
        MoeColors.dark,
        MoeColors.jellyLight,
        MoeColors.jellyDark,
      ]) {
        expect(_contrast(colors.ink, colors.bg), greaterThanOrEqualTo(7.0));
        expect(_contrast(colors.inkSoft, colors.bg), greaterThanOrEqualTo(4.5));
        expect(_contrast(colors.muted, colors.bg), greaterThanOrEqualTo(4.5));
        expect(
          _contrast(colors.accentInk, colors.bg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(colors.accentInk, colors.accentSoft),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(colors.onAccent, colors.accentInk),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    test('浅色到深色可以连续插值，不丢令牌', () {
      final mid = MoeColors.light.lerp(MoeColors.dark, 0.5);
      expect(mid.bg, isNot(MoeColors.light.bg));
      expect(mid.bg, isNot(MoeColors.dark.bg));
      expect(mid.accentInk, isNot(MoeColors.light.accentInk));
    });

    test('主题挂载颜色扩展与完整文字层级', () {
      final light = moeLightTheme;
      final dark = moeDarkTheme;
      expect(light.extension<MoeColors>(), MoeColors.light);
      expect(dark.extension<MoeColors>(), MoeColors.dark);
      expect(
        light.textTheme.bodyLarge?.fontFamilyFallback,
        contains('PingFang SC'),
      );
      expect(dark.textTheme.headlineMedium?.fontWeight, FontWeight.w700);
    });

    test('两套主题风格各自挂载浅深色板，默认奶油烘焙', () {
      expect(MoeThemeStyle.fromName('jelly'), MoeThemeStyle.jelly);
      expect(MoeThemeStyle.fromName('neon'), MoeThemeStyle.cream);
      expect(MoeThemeStyle.fromName(null), MoeThemeStyle.cream);

      final creamLight = buildMoeTheme(Brightness.light);
      expect(creamLight.extension<MoeColors>(), MoeColors.light);
      expect(creamLight.extension<MoeColors>()!.isJelly, isFalse);

      final jellyLight = moeThemeFor(MoeThemeStyle.jelly, Brightness.light);
      final jellyDark = moeThemeFor(MoeThemeStyle.jelly, Brightness.dark);
      expect(jellyLight.extension<MoeColors>(), MoeColors.jellyLight);
      expect(jellyDark.extension<MoeColors>(), MoeColors.jellyDark);
      expect(jellyLight.extension<MoeColors>()!.isJelly, isTrue);
      // 两套风格的色板确实不同，不是只换名字。
      expect(MoeColors.jellyLight.accent, isNot(MoeColors.light.accent));
      expect(MoeColors.jellyDark.bg, isNot(MoeColors.dark.bg));
      expect(
        MoeColors.forTheme(MoeThemeStyle.cream, Brightness.dark),
        MoeColors.dark,
      );
    });

    test('琉璃果冻的强调色渐变与玻璃描边令牌齐全', () {
      for (final colors in <MoeColors>[
        MoeColors.jellyLight,
        MoeColors.jellyDark,
      ]) {
        expect(colors.accent2, isNot(colors.accent));
        expect(colors.glassLine.a, greaterThan(0));
        expect(colors.glassShine.a, greaterThan(0));
        expect(colors.meshA.a, greaterThan(0));
        expect(colors.meshB.a, greaterThan(0));
        expect(colors.meshC.a, greaterThan(0));
      }
      // 深色琉璃果冻的表面自带低透明度，surfaceAt 不能把它叠成灰白。
      final darkSurface = MoeColors.jellyDark.surfaceAt(0.72);
      expect(darkSurface.a, lessThan(0.1));
      expect(
        MoeColors.jellyLight.surfaceAt(0.6).a,
        lessThan(MoeColors.jellyLight.surface.a),
      );
      expect(MoeColors.light.surfaceAt(0.72).a, closeTo(0.72, 1e-6));
      // 半透明表面叠到实色底上仍是实色，不会把卡片洗成灰白。
      final blended = MoeColors.jellyDark.surfaceOver(
        MoeColors.jellyDark.accentSoft,
        0.65,
      );
      expect(blended.a, 1.0);
      expect(blended, isNot(MoeColors.jellyDark.surface));
      expect(
        MoeColors.light.surfaceOver(MoeColors.light.accentSoft, 0.5).a,
        1.0,
      );
      // 跨风格插值时 style 在中点切换，不会永远停在起始风格。
      final mid = MoeColors.light.lerp(MoeColors.jellyLight, 0.6);
      expect(mid.style, MoeThemeStyle.jelly);
    });
  });
}
